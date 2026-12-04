# Pollock

Pollock is a single-threaded Zig chess engine for standard-chess UCI GUIs. This snapshot uses Pieter te Brake's (Pollock's co-creator) legal move generator and a Wide1024 network trained on 30 billion positions with evaluations from Leela Chess Zero's BT4 network.

## Build and play

Use Zig 0.17.1.

```powershell
zig build -Doptimize=ReleaseFast -j1
.\zig-out\bin\pollock.exe uci --weights .\played\wide1024-30b.pnn
```

In a chess GUI, add `zig-out\bin\pollock.exe` as a UCI engine and set `EvalFile` to the absolute path of `played\wide1024-30b.pnn`. Use standard chess and turn off pondering.

The Windows bundle of the 661M release contains the exact native executable used for its games. After extracting it, run `.\pollock.exe uci --weights .\played\wide1024-661m.pnn`. This build uses AVX2, BMI1, BMI2, F16C, LZCNT and POPCNT. Build from source for a different CPU target.

See [Wide1024 30B](docs/releases/wide1024-30b.md) for how the current network was trained and tested, and the [661M release provenance](docs/releases/wide1024-661m.md) for the earlier release.

## UCI support

Use `go depth`, `go nodes`, `go movetime`, or standard game clocks with `wtime`, `btime`, `winc`, `binc`, and optional `movestogo`. Use `go infinite` followed by `stop` for analysis. Put `searchmoves` last when restricting root moves. A pending re-search can put the reported node count slightly over its limit. For mate analysis, use a time or depth limit.

## Checks

```powershell
zig build test -Doptimize=ReleaseSafe -j1
python tests/uci_smoke.py zig-out/bin/pollock.exe
python tests/verify_arena.py
.\zig-out\bin\pollock.exe bench
```

`bench` searches 48 positions from the archived games to depth 10 with `played\wide1024-661m.pnn` and prints `<nodes> nodes <nps> nps`. The node count is the bench signature. A change that should not alter search must leave it unchanged. Use `bench --weights <path> [depth]` for another network or depth.

To compare two builds or two networks on the clock, run a [paired Fastchess match](tools/match/README.md).

## Games

The 661M release archives 144 Fastchess games against nine opponents from the original gauntlet. Each matchup uses eight openings with both colors, 15 seconds plus 0.15 seconds per move, one thread, and 64 MiB hash where supported.

Parentheses show the CCRL Blitz anchor ratings from 2026-11-21.

| Opponent | W–D–L | Points |
| --- | ---: | ---: |
| Vajolet2 3.2 (3400) | 8–7–1 | 11.5/16 |
| Stockfish 10 (3511) | 1–8–7 | 5/16 |
| Ethereal 12.50 (3395) | 6–8–2 | 10/16 |
| Xiphos 0.6 (3354) | 10–6–0 | 13/16 |
| Laser 1.7 (3292) | 8–5–3 | 10.5/16 |
| Fire 8.2 (3481) | 3–10–3 | 8/16 |
| Berserk 5.0 (3452) | 8–6–2 | 11/16 |
| Weiss 2.0 (3318) | 7–8–1 | 11/16 |
| Defenchess 2.2 (3280) | 10–5–1 | 12.5/16 |
| **Total** | **61–63–20** | **92.5/144** |

Pollock scored 64% against these 9 older engines at 15+0.15, which implies about 3493 Elo. That number is by no means official or very robust.

[Played games and benchmark metadata](arena_archive_played_games/games.json)
