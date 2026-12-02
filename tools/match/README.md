# Compare two Pollock builds

The candidate and baseline play each opening once with each color. Both use a single search thread and 64 MiB of hash. The default clock is 15 seconds plus 0.15 seconds per move, the release time control.

Use Python 3.11 or newer and install the PGN reader with `python -m pip install chess==1.11.2`. Put Fastchess on PATH or pass `--fastchess PATH`. The runner uses the JSON events and pentanomial report available in [Fastchess v1.8.3-alpha](https://github.com/Disservin/fastchess/tree/d7b47e8dec6b564aaf4cbb2922ab37e6c6761e75).

On Windows, the measured Pollock executable disconnected at the start of play with the unmodified Fastchess build. The tested build gives the child process a blocking stdin pipe. Build it in a MinGW shell from the Pollock repository root.

```sh
git clone https://github.com/Disservin/fastchess.git ../fastchess
git -C ../fastchess checkout --detach d7b47e8dec6b564aaf4cbb2922ab37e6c6761e75
git -C ../fastchess apply "$(pwd)/tools/match/windows-stdin.patch"
make -C ../fastchess -j
```

Pass `--fastchess ../fastchess/fastchess.exe` to use this build.

On Apple Silicon, use Zig 0.17.1 for macOS aarch64 and Xcode Command Line Tools. Build both programs natively and run the same 16-game check with Python 3.11+ from an environment containing `chess==1.11.2`.

```sh
zig build -Doptimize=ReleaseFast -j1
git clone --branch v1.8.3-alpha --depth 1 https://github.com/Disservin/fastchess.git ../fastchess
make -C ../fastchess -j CXX=clang++
python3 tools/match/run.py --fastchess ../fastchess/fastchess --baseline zig-out/bin/pollock --candidate zig-out/bin/pollock --clock 3+0.03 --out ../pollock-matches/check-mac
```

## Check the setup

From the repository root, play the same release against itself. This uses eight positions from the archived release games. Expect sixteen games, eight complete pairs and zero time losses. The two sides can score differently.

```powershell
python tools/match/run.py --baseline zig-out/bin/pollock.exe --candidate zig-out/bin/pollock.exe --clock 3+0.03 --out ../pollock-matches/check
```

## Test one change

For a search change, supply two executables with the same network. For a network change, supply one executable twice and change only `--candidate-weights`. Both sides default to the release weights. Pass `--baseline-commit` and `--candidate-commit` to record the revisions used to build the binaries.

For 1000 games, unpack a standard-chess EPD book with at least 500 distinct positions. The example uses Stockfish's collection of eight-move openings evaluated between +90 and +99 centipawns. The runner samples without replacement using the supplied seed. It uses each position's pieces, side to move, castling rights and en passant square, and starts the halfmove clock at zero. [Download the opening book](https://github.com/official-stockfish/books/blob/master/8mvs_%2B90_%2B99.epd.zip)

```powershell
python tools/match/run.py --baseline ../baseline/pollock.exe --candidate ../candidate/pollock.exe --book ../books/8mvs_+90_+99.epd --seed 42 --pairs 500 --jobs 4 --clock 3+0.03 --out ../pollock-matches/search-01
```

Use one concurrent game per free physical core. Check for time losses at the intended concurrency before screening changes. Confirm promising results on fresh positions at `15+0.15`.

The default match plays the full budget. Add `--sprt` before starting to test 0 Elo (H0) against +5 logistic Elo (H1), with 5% error probabilities. An SPRT that reaches the pair limit between the decision boundaries is inconclusive.

## Read the result

`match.json` records the command, versions supplied by the builder and SHA-256 hashes of the executables, networks and books before play. The output folder also holds the selected openings, PGN, Fastchess log and event stream. Each run needs a new folder.

`result.json` reports wins, draws and losses from the candidate's side. Its five pair counts correspond to 0, ½, 1, 1½ and 2 points per opening. The runner replays the PGN and checks those counts against Fastchess. The Elo difference and approximate 95% error come from Fastchess's paired report. Undefined values are `null`. For an SPRT, use the decision and log-likelihood ratio (LLR) to interpret the stop. Games left without a return game at an early stop appear under `unpaired_games`.
