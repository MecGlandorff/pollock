const std = @import("std");

const pollock = @import("pollock");
const move_generation = pollock.move_generation;

const Limits = pollock.Limits;
const Move = pollock.Move;
const MoveList = pollock.MoveList;
const Position = pollock.Position;

pub const max_search_depth = 256;

/// Internal score scale. `Score` (cp/mate) is only used for reporting.
const infinity: i32 = 32000;
const mate_value: i32 = 31000;
const mate_bound: i32 = mate_value - max_search_depth;

pub const Score = union(enum) {
    cp: i32,
    /// Signed number of moves until mate (negative: we are getting mated).
    mate: i32,
};

pub const Info = struct {
    depth: u32,
    seldepth: u32,
    score: Score,
    nodes: u64,
    time_ms: u64,
    hashfull: u32,
    /// Only valid for the duration of the callback.
    pv: []const Move,
};

/// Plain-data event sink. Callbacks run on worker 0 only.
pub const Listener = struct {
    context: *anyopaque,
    onInfo: *const fn (context: *anyopaque, info: *const Info) void,
    onBestMove: *const fn (context: *anyopaque, best: ?Move, ponder: ?Move) void,
};

/// Published node count of one worker, alone on its cache line to avoid false sharing.
pub const Counter = struct {
    value: std.atomic.Value(u64) align(std.atomic.cache_line) = .init(0),
};

/// Unwinds the recursion when the search is aborted.
pub const SearchError = error{Stopped};

/// State shared by all workers. `limits` and `listener` are written by `Engine.go` before the
/// pool is woken, and are read-only during the search.
pub const Shared = struct {
    stop: std.atomic.Value(bool) = .init(false),
    /// True from `go` until worker 0 is about to report `bestmove`.
    searching: std.atomic.Value(bool) = .init(false),

    root: *const Position,

    limits: Limits = undefined,
    listener: Listener = undefined,
    counters: []Counter = &.{},

    // time_manager: TimeManager,
    // tt: TranspositionTable,
};

fn toScore(value: i32) Score {
    if (value >= mate_bound)
        return .{ .mate = @divTrunc(mate_value - value + 1, 2) };

    if (value <= -mate_bound)
        return .{ .mate = -@divTrunc(mate_value + value, 2) };

    return .{ .cp = value };
}

/// Per-thread search state. Initialized in place and never moved.
pub const Searcher = struct {
    id: usize,
    shared: *Shared,
    counter: *Counter,

    position: Position,
    /// `states[ply]`; one extra slot because `doMove` at the deepest ply writes `ply + 1`.
    states: [max_search_depth + 1]Position.State,

    root_moves: MoveList,

    /// Triangular PV table: `pv_table[ply][0..pv_len[ply]]` is the PV from that ply.
    pv_table: [max_search_depth + 1][max_search_depth]Move,
    pv_len: [max_search_depth + 1]usize,

    nodes: u64,
    seldepth: u32,
    best: ?Move,
    ponder: ?Move,

    pub fn init(
        searcher: *Searcher,
        id: usize,
        shared: *Shared,
        counter: *Counter,
    ) void {
        searcher.id = id;
        searcher.shared = shared;
        searcher.counter = counter;
        searcher.position = undefined;
        searcher.states = undefined;
        searcher.root_moves = .{};
        searcher.pv_table = undefined;
        searcher.pv_len = @splat(0);
        searcher.nodes = 0;
        searcher.seldepth = 0;
        searcher.best = null;
        searcher.ponder = null;
    }

    /// Runs on the worker's own thread, so the root copies happen in parallel.
    fn prepare(searcher: *Searcher) void {
        searcher.nodes = 0;
        searcher.seldepth = 0;
        searcher.best = null;
        searcher.ponder = null;
        searcher.pv_len = @splat(0);
        searcher.counter.value.store(0, .monotonic);

        searcher.position = searcher.shared.root.*;
        searcher.states[0] = searcher.position.state.*;
        searcher.position.state = &searcher.states[0];

        searcher.root_moves.clear();
        move_generation.generateLegalMoves(&searcher.position, &searcher.root_moves, .all);
    }

    /// Iterative deepening. Runs on every worker.
    pub fn iterativeDeepening(searcher: *Searcher) void {
        searcher.prepare();

        const shared = searcher.shared;
        const is_main = searcher.id == 0;
        const max_depth: u32 = shared.limits.depth orelse max_search_depth;

        // Depth 1 always runs, so there is a move to report even if stopped immediately.
        var depth: u32 = 1;
        while (depth <= max_depth and (depth == 1 or !shared.stop.load(.monotonic))) : (depth += 1) {
            // An aborted iteration is discarded: `best` stays that of the last completed depth.
            const score = searcher.rootSearch(depth) catch break;

            if (searcher.pv_len[0] == 0)
                break; // No legal moves.

            searcher.best = searcher.pv_table[0][0];
            searcher.ponder = if (searcher.pv_len[0] > 1) searcher.pv_table[0][1] else null;

            if (is_main) {
                searcher.reportInfo(depth, score);
                // TODO(time): if (!shared.time_manager.shouldStartDepth(nowMs())) break;
            }
        }

        // Publish the final count so worker 0's sum is exact.
        searcher.counter.value.store(searcher.nodes, .monotonic);

        // Must not return before `stop` / `ponderhit`, or `run()` would stop the helpers early.
        if (is_main and shared.limits.waitsForStop())
            searcher.waitForStop();
    }

    fn rootSearch(searcher: *Searcher, depth: u32) SearchError!Score {
        const value = try searcher.search(@intCast(depth), -infinity, infinity, 0);

        return toScore(value);
    }

    /// Fail-soft negamax alpha-beta. Every recursive call is `try`'d, so `error.Stopped`
    /// unwinds the whole tree.
    fn search(
        searcher: *Searcher,
        depth: i32,
        alpha_in: i32,
        beta: i32,
        ply: usize,
    ) SearchError!i32 {
        searcher.pv_len[ply] = 0;

        try searcher.countNode();
        searcher.seldepth = @max(searcher.seldepth, @as(u32, @intCast(ply)));

        if (ply > 0 and searcher.isDraw())
            return 0;

        if (ply >= max_search_depth or depth <= 0)
            return searcher.evaluate(); // TODO: quiescence search

        // Non-root nodes generate into a local list; the root reuses the prepared one.
        var local: MoveList = .{};
        const list: *const MoveList = if (ply == 0) &searcher.root_moves else blk: {
            move_generation.generateLegalMoves(&searcher.position, &local, .all);
            break :blk &local;
        };
        const moves = list.slice();

        // No legal moves: mated (prefer shorter mates) or stalemate.
        if (moves.len == 0)
            return 0;
        // return if (searcher.position.inCheck()) -mate_value + @as(i32, @intCast(ply)) else 0;

        var alpha = alpha_in;
        var best_value: i32 = -infinity;

        for (moves) |move| {
            searcher.position.doMove(move, &searcher.states[ply + 1]);
            const result = searcher.search(depth - 1, -beta, -alpha, ply + 1);
            // Undo before unwrapping, so an abort leaves the position restored.
            searcher.position.undoMove(move);

            const value = -(try result);

            if (value > best_value) {
                best_value = value;

                if (value > alpha) {
                    alpha = value;

                    // PV = this move followed by the child's PV.
                    const child_len = searcher.pv_len[ply + 1];
                    searcher.pv_table[ply][0] = move;
                    @memcpy(
                        searcher.pv_table[ply][1 .. 1 + child_len],
                        searcher.pv_table[ply + 1][0..child_len],
                    );
                    searcher.pv_len[ply] = 1 + child_len;

                    if (alpha >= beta)
                        break; // Beta cutoff.
                }
            }
        }

        return best_value;
    }

    fn isDraw(searcher: *const Searcher) bool {
        const position = &searcher.position;

        return position.halfmoveClock() >= 100 or position.state.repetition != 0;
    }

    /// Static evaluation from the side to move's point of view.
    fn evaluate(searcher: *const Searcher) i32 {
        _ = searcher;

        return 0; // TODO
    }

    /// Call once per node. Publishes the count and polls for stop every 1024 nodes.
    fn countNode(searcher: *Searcher) SearchError!void {
        searcher.nodes += 1;
        if (searcher.nodes % 1024 != 0)
            return;

        const shared = searcher.shared;
        searcher.counter.value.store(searcher.nodes, .monotonic);

        if (shared.stop.load(.monotonic))
            return error.Stopped;

        if (searcher.id == 0) {
            if (searcher.totalNodes() >= (shared.limits.nodes orelse std.math.maxInt(u64)))
                return error.Stopped;

            // TODO(time): if (shared.time_manager.hardExpired(nowMs())) return error.Stopped;
        }
    }

    fn totalNodes(searcher: *const Searcher) u64 {
        var total: u64 = 0;
        for (searcher.shared.counters) |*counter|
            total += counter.value.load(.monotonic);

        return total;
    }

    fn reportInfo(searcher: *const Searcher, depth: u32, score: Score) void {
        const listener = searcher.shared.listener;

        listener.onInfo(listener.context, &.{
            .depth = depth,
            .seldepth = searcher.seldepth,
            .score = score,
            .nodes = searcher.totalNodes(),
            .time_ms = 0, // TODO(time)
            .hashfull = 0, // TODO(tt)
            .pv = searcher.pv_table[0][0..searcher.pv_len[0]],
        });
    }

    fn waitForStop(searcher: *Searcher) void {
        // TODO: sleep until `stop` or `ponderhit` (a condition or event, not polling).
        _ = searcher;
    }

    /// Worker 0 only, after all helpers have parked.
    pub fn report(searcher: *Searcher) void {
        const listener = searcher.shared.listener;

        listener.onBestMove(listener.context, searcher.best, searcher.ponder);
    }
};
