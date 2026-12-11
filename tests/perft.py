#!/usr/bin/env python3
"""Runs EPD perft suites against a UCI engine and logs every position and depth live.

Each EPD line looks like `<fen> ;D1 20 ;D2 400 ...`. The FEN may omit the halfmove clock and fullmove number.

    ./perft.py [--engine COMMAND] [--max-nodes N] [--timeout S] [-x]

The suites are listed in `SUITES` below. Every position gets a fresh engine process, so a crash only loses that
position, and its panic output is shown.
"""

import argparse
import os
import queue
import shlex
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent

# Colors are only used on a terminal, and not if NO_COLOR is set.
COLOR = sys.stdout.isatty() and "NO_COLOR" not in os.environ


def green(text):
    return f"\033[32m{text}\033[0m" if COLOR else text


def red(text):
    return f"\033[31m{text}\033[0m" if COLOR else text


# Default engine, relative to this script.
ENGINE = "../zig-out/bin/pollock"

# (EPD file relative to this script, whether it is Chess960). Rename these to your files.
SUITES = [
    ("perft/base.epd", False),
    ("perft/standard.epd", False),
    ("perft/ferdy-double-checks.epd", False),
    ("perft/chess960.epd", True),
    ("perft/marcel.epd", False),
]


class EngineError(Exception):
    pass


class Engine:
    def __init__(self, command):
        self.proc = subprocess.Popen(
            shlex.split(command),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,  # Panics are written to stderr, and belong in the same stream.
            text=True,
            bufsize=1,
        )
        self.lines = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.proc.stdout:
            self.lines.put(line.rstrip("\n"))
        self.lines.put(None)  # EOF

    def send(self, command):
        try:
            self.proc.stdin.write(command + "\n")
            self.proc.stdin.flush()
        except BrokenPipeError:
            raise EngineError("engine exited")

    def read_until(self, prefix, timeout):
        """Returns the first line starting with `prefix` and the lines before it."""
        deadline = time.monotonic() + timeout
        others = []

        while True:
            try:
                line = self.lines.get(timeout=max(deadline - time.monotonic(), 0.001))
            except queue.Empty:
                raise EngineError(f"timeout after {timeout:.0f}s")

            if line is None:
                self.proc.wait()
                output = "\n".join(others[-40:])
                raise EngineError(f"engine exited with code {self.proc.returncode}\n{output}")

            if line.startswith(prefix):
                return line, others

            others.append(line)

    def close(self):
        self.proc.kill()
        self.proc.wait()


def parse_line(line):
    """Returns the FEN and a list of (depth, nodes)."""
    fen_part, *entries = line.split(";")
    fen = " ".join(fen_part.split())

    # EPD has four fields, the engine wants six.
    if len(fen.split()) == 4:
        fen += " 0 1"

    results = []
    for entry in entries:
        words = entry.split()
        if not words:
            continue  # Trailing `;`.

        label = words[0]
        if len(words) < 2 or label[0] not in "Dd" or not label[1:].isdigit() or not words[1].isdigit():
            raise ValueError(f"malformed entry '{entry.strip()}'")

        results.append((int(label[1:]), int(words[1])))

    return fen, results


def run_position(command, fen, results, chess960, args):
    """Logs the depths of one position as they finish. Returns the number of failures."""
    failures = 0
    engine = Engine(command)

    try:
        engine.send(f"setoption name UCI_Chess960 value {'true' if chess960 else 'false'}")
        engine.send(f"position fen {fen}")
        engine.send("isready")

        # Rejected commands are reported as `info string`, which we treat as errors.
        _, others = engine.read_until("readyok", args.timeout)
        errors = [line for line in others if line.startswith("info string")]
        if errors:
            raise EngineError("; ".join(errors))

        for depth, expected in results:
            if args.max_nodes and expected > args.max_nodes:
                print(f" D{depth}=skipped", end="", flush=True)
                continue

            start = time.monotonic()
            engine.send(f"perft {depth}")
            line, _ = engine.read_until("Nodes searched:", args.timeout)
            actual = int(line.split(":")[1])
            elapsed = time.monotonic() - start

            if actual == expected:
                print(green(f" D{depth}=ok({elapsed:.2f}s)"), end="", flush=True)
            else:
                print(red(f" D{depth}=FAIL(got {actual}, expected {expected})"), end="", flush=True)
                failures += 1
    except EngineError as error:
        print(red(f"\n  ERROR: {error}"), end="", flush=True)
        failures += 1
    finally:
        engine.close()
        print(flush=True)

    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--engine", default=str(ROOT / ENGINE), help="engine command (default: %(default)s)")
    parser.add_argument("--max-nodes", type=int, default=0, help="skip entries with more expected nodes (0: no limit)")
    parser.add_argument("--timeout", type=float, default=600, help="seconds allowed per command (default: 600)")
    parser.add_argument("-x", "--exitfirst", action="store_true", help="stop at the first failing position")
    args = parser.parse_args()

    total = failed_positions = 0
    start = time.monotonic()

    for name, chess960 in SUITES:
        path = ROOT / name

        with open(path) as file:
            lines = file.read().splitlines()

        for line_number, line in enumerate(lines, 1):
            line = line.strip()
            if not line or line.startswith("#"):
                continue

            try:
                fen, results = parse_line(line)
            except ValueError as error:
                print(red(f"{name}:{line_number}: {error}"))
                failed_positions += 1
                total += 1
                continue

            print(f"{name}:{line_number} {fen}:", end="", flush=True)

            total += 1
            if run_position(args.engine, fen, results, chess960, args):
                failed_positions += 1
                if args.exitfirst:
                    break
        else:
            continue
        break

    summary = f"{total - failed_positions}/{total} positions passed in {time.monotonic() - start:.1f}s"
    print("\n" + (red(summary) if failed_positions else green(summary)))
    return 1 if failed_positions else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
