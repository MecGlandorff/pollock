# Roadmap

The goal is to make Pollock as strong as possible, with a network trained on evaluations from strong teachers and a search we write ourselves. Every change has to prove itself in testing.

Each idea is one branch, one PR and one SPRT, and it is merged only when the SPRT accepts H1. A search change ends its commit body with `Bench: <nodes>` from `pollock.exe bench`. A speed change must leave that node count unchanged. We write every feature ourselves from the idea. Many published engines are GPL, and Pollock is Apache 2.0.

## 1. Testing

Most search ideas are worth a few Elo, which our current tests can't see. Before anything else, we need a pipeline that can measure small changes.

- Run a self-hosted OpenBench server on the Windows workstation, with the Mac as a second client.
- Test gains with tight bounds at a short time control, and confirm deeper ideas at a longer one.
- Test removals and simplifications against "not worse".

Until OpenBench runs, use Fastchess directly.

```powershell
fastchess.exe `
  -engine cmd=dev.exe name=dev args="--weights C:\path\to\wide1024-661m.pnn" `
  -engine cmd=base.exe name=base args="--weights C:\path\to\wide1024-661m.pnn" `
  -each tc=10+0.1 option.Hash=16 "option.Move Overhead=35" `
  -openings file=UHO_Lichess_4852_v1.epd format=epd order=random `
  -repeat -rounds 50000 -concurrency 7 `
  -resign movecount=3 score=600 -draw movenumber=40 movecount=8 score=10 `
  -sprt elo0=0 elo1=3 alpha=0.05 beta=0.05 model=normalized `
  -pgnout file=dev-vs-base.pgn
```

Build each side with `zig build -Doptimize=ReleaseFast -j1` and copy `zig-out\bin\pollock.exe` under its own name. The book is `UHO_Lichess_4852_v1.epd` from the official-stockfish/books repository. Set `-concurrency` to one less than the number of physical cores.

## 2. Search

Search ideas interact, so some will only pay off once several are in and tuned together.

- Finish the history work on `feat/capture-history` and `feat/continuation-history`, and find out how fast history should learn at shallow depth.
- Make pruning and reductions aware of whether the position is improving.
- Reuse more of what the transposition table knows, including the static eval.
- Extend moves that are clearly better than every alternative, and find out whether the check extension still earns its place.
- Make reductions finer and driven by history, for captures as well as quiets.
- Spend more time when the search is unsure about the best move.

## 3. Tuning

Expose the search constants in a tuning build and tune them together with SPSA after each batch of search work. That way Pollock's constants come from its own search and network.

## 4. Network

The network has the most room to grow. Each new net plays an SPRT against the current one.

- Train the current shape on an order of magnitude more data and for longer, using a faster trainer.
- Find out which teachers make the best training data. Leela's BT4 is the teacher now; McChess and other engines come later, alone or mixed.
- Add game results to the training target.
- Grow the shape: layers after the accumulator, more king buckets, and training through the integer inference.
- Improve the training data with Pollock's own search, by relabelling or by generating positions.
- Later, once the speed cost is under control: inputs that describe which pieces attack which.

## 5. Speed and threads

Profile-guided builds, a cache-friendlier transposition table and faster incremental evaluation. After that, several search threads for the multi-CPU rating lists.
