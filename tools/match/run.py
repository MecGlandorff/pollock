"""Play two Pollock builds on paired openings and recount the PGN from Candidate's side."""

import argparse
from collections import Counter, defaultdict, deque
import hashlib
import json
import math
from pathlib import Path
import random
import re
import shutil
import subprocess
import sys

import chess
import chess.pgn


HERE = Path(__file__).resolve().parent
WEIGHTS = HERE.parents[1] / "played/wide1024-661m.pnn"
WHITE_SCORE = {"1-0": 1, "1/2-1/2": 0.5, "0-1": 0}


def file_record(path):
    with path.open("rb") as stream:
        return {"path": str(path), "sha256": hashlib.file_digest(stream, "sha256").hexdigest()}


def write_json(path, data):
    path.write_text(json.dumps(data, indent=2, allow_nan=False) + "\n", encoding="utf-8")


def select_openings(book, pairs, seed):
    positions = {}
    with book.open(encoding="utf-8-sig") as stream:
        for line in stream:
            if line.strip() and not line.lstrip().startswith("#"):
                board = chess.Board(" ".join(line.split()[:4]))
                if not board.is_valid():
                    raise ValueError(f"Invalid opening: {line.strip()}")
                positions[board.epd()] = None
    if len(positions) < pairs:
        raise ValueError(f"Requested {pairs} pairs, book contains {len(positions)} unique positions")
    return random.Random(seed).sample(list(positions), pairs)


def recount(pgn, openings):
    pairs = defaultdict(dict)
    flags = Counter()
    outcomes = Counter()
    with pgn.open(encoding="utf-8") as stream:
        while (game := chess.pgn.read_game(stream)) is not None:
            headers = game.headers
            white, black = headers["White"], headers["Black"]
            position = game.board().epd()
            number = int(headers["Round"])
            if (game.errors or {white, black} != {"Candidate", "Baseline"}
                    or not 1 <= number <= len(openings) or position != openings[number - 1]):
                raise ValueError(f"Invalid game or unexpected players/opening in round {headers['Round']}")
            if white in pairs[position]:
                raise ValueError(f"Duplicate color for opening {position}")
            score = WHITE_SCORE[headers["Result"]]
            termination = headers["Termination"]
            if termination == "normal":
                if sum(1 for _ in game.mainline_moves()) != int(headers["PlyCount"]):
                    raise ValueError(f"Incomplete movetext in round {number}")
                if game.end().board().result(claim_draw=True) != headers["Result"]:
                    raise ValueError(f"Result disagrees with final position in round {number}")
            elif termination == "time forfeit" and score != 0.5:
                flags[black if score == 1 else white] += 1
            else:
                raise ValueError(f"Invalid match termination: {termination} in round {headers['Round']}")
            points = score if white == "Candidate" else 1 - score
            pairs[position][white] = points
            outcomes[points] += 1

    buckets = [0] * 5  # Candidate points from both colors: 0, 0.5, 1, 1.5, 2.
    for colors in pairs.values():
        if len(colors) == 2:
            buckets[int(2 * sum(colors.values()))] += 1
    return {
        "wins": outcomes[1], "draws": outcomes[0.5], "losses": outcomes[0],
        "pair_counts": buckets, "unpaired_games": sum(outcomes.values()) - 2 * sum(buckets),
        "time_losses": {name: flags[name] for name in ("Candidate", "Baseline")},
    }


def decision(reason, pairs, maximum, sprt):
    if sprt and reason in ("sprt_h0", "sprt_h1") and 0 < pairs <= maximum:
        return {"sprt_h0": "H0", "sprt_h1": "H1"}[reason]
    if reason == "completed" and pairs == maximum:
        return "inconclusive" if sprt else "fixed_budget"
    raise ValueError(f"Unexpected stop: {reason}, {pairs}/{maximum} complete pairs")


def finish(folder, openings, sprt):
    with (folder / "events.jsonl").open(encoding="utf-8") as events:
        last = deque(events, maxlen=1)
    if not last or (end := json.loads(last[0]))["event"] != "tournament_finished":
        raise ValueError("Missing Fastchess finish event")
    result = recount(folder / "games.pgn", openings)
    result["decision"] = decision(end["reason"], sum(result["pair_counts"]), len(openings), sprt)
    result["stop_reason"] = end["reason"]

    log = (folder / "fastchess.log").read_text(encoding="utf-8", errors="replace")
    counts = re.findall(r"^Ptnml\(0-2\): (\[[\d, ]+\])", log, re.MULTILINE)
    if not counts or json.loads(counts[-1]) != result["pair_counts"]:
        raise ValueError("PGN pair scores disagree with the final Fastchess report")
    reports = re.findall(r"^Elo: (\S+) \+/- (\S+), nElo:", log, re.MULTILINE)
    if not reports:
        raise ValueError("Missing Fastchess Elo report")
    elo, error = map(float, reports[-1])
    result["elo_difference"] = elo if math.isfinite(elo) else None
    result["paired_95_error"] = error if math.isfinite(error) else None
    if sprt:
        reports = re.findall(r"^LLR: (\S+)", log, re.MULTILINE)
        if not reports:
            raise ValueError("Missing Fastchess SPRT report")
        llr = float(reports[-1])
        result["llr"] = llr if math.isfinite(llr) else None
    return result


def run(args):
    fastchess = shutil.which(str(args.fastchess))
    if not fastchess:
        raise ValueError("Fastchess executable not found. Use --fastchess PATH.")
    fastchess = Path(fastchess).resolve()
    version = subprocess.check_output([fastchess, "-version"], text=True).strip()
    book = args.book.resolve(strict=True)
    openings = select_openings(book, args.pairs, args.seed)
    command = [str(fastchess)]
    players = {}
    for name in ("Candidate", "Baseline"):
        role = name.lower()
        exe = getattr(args, role).resolve(strict=True)
        weights = getattr(args, role + "_weights").resolve(strict=True)
        players[name] = {"executable": file_record(exe), "weights": file_record(weights),
                         "source_commit": getattr(args, role + "_commit")}
        command.extend(["-engine", f"name={name}", f"cmd={exe}", f"dir={weights.parent}",
                        f'args=uci --weights "{weights.name}"'])
    command.extend(["-each", "proto=uci", "option.Hash=64", f"tc={args.clock}", "timemargin=0",
                    "-rounds", str(args.pairs), "-repeat", "-concurrency", str(args.jobs),
                    "-openings", "file=openings.epd", "format=epd", "order=sequential",
                    "-pgnout", "file=games.pgn", "nodes=true", "timeleft=true",
                    "-events", "file=events.jsonl", "-report", "penta=true", "-ratinginterval", "1"])
    if args.sprt:
        command.extend(["-sprt", "elo0=0", "elo1=5", "alpha=0.05", "beta=0.05", "model=logistic"])

    folder = args.out.resolve()
    folder.mkdir(parents=True, exist_ok=False)
    selected = folder / "openings.epd"
    selected.write_text("\n".join(openings) + "\n", encoding="ascii")
    write_json(folder / "match.json", {
        "players": players, "fastchess": {**file_record(fastchess), "version": version},
        "source_book": file_record(book), "selected_book": file_record(selected), "seed": args.seed,
        "command": command,
    })
    with (folder / "fastchess.log").open("w", encoding="utf-8") as log:
        played = subprocess.run(command, cwd=folder, stdout=log, stderr=subprocess.STDOUT)
    if played.returncode:
        raise ValueError(f"Fastchess exited with code {played.returncode}. See {folder / 'fastchess.log'}")

    result = finish(folder, openings, args.sprt)
    write_json(folder / "result.json", result)
    print(json.dumps(result, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for role in ("baseline", "candidate"):
        parser.add_argument("--" + role, type=Path, required=True, metavar="EXE")
        parser.add_argument("--" + role + "-weights", type=Path, default=WEIGHTS, metavar="PNN")
        parser.add_argument("--" + role + "-commit", help="source commit supplied by the builder")
    parser.add_argument("--fastchess", default="fastchess")
    parser.add_argument("--book", type=Path, default=HERE / "smoke.epd")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--pairs", type=int, default=8)
    parser.add_argument("--clock", choices=["15+0.15", "3+0.03"], default="15+0.15")
    parser.add_argument("--jobs", type=int, default=1)
    parser.add_argument("--sprt", action="store_true", help="test 0 versus +5 logistic Elo up to the pair limit")
    parser.add_argument("--out", type=Path, required=True, help="new directory for this match")
    args = parser.parse_args()
    if args.pairs < 1 or args.jobs < 1:
        parser.error("--pairs and --jobs must be positive")
    try:
        run(args)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        sys.exit(f"Match failed: {error}")


if __name__ == "__main__":
    main()
