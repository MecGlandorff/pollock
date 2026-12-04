const std = @import("std");

const pollock = @import("pollock");
const move_generation = pollock.move_generation;

const Limits = pollock.Limits;
const Move = pollock.Move;
const MoveList = pollock.MoveList;
const Position = pollock.Position;

pub const max_search_depth = 256;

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

// State shared by all workers. `limits` and `listener` are written by `Engine.go` before the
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

/// Per-thread search state. Initialized in place and never moved.
pub const Searcher = struct {
    id: usize,
    shared: *Shared,
    counter: *Counter,

    position: Position,
    /// `states[ply]`; one extra slot because `doMove` at the deepest ply writes `ply + 1`.
    states: [max_search_depth + 1]Position.State,
    root_moves: MoveList,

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
        searcher.* = .{
            .id = id,
            .shared = shared,
            .counter = counter,
            .position = undefined,
            .states = undefined,
            .root_moves = .ini,
            .pv_table = undefined,
            .pv_len = @splat(0),
            .nodes = 0,
            .seldepth = 0,
            .best = null,
            .ponder = null,
        };
    }

    /// Runs on the worker's own thread, so the root copies happen in parallel.
    fn prepare(searcher: *Searcher) void {
        searcher.nodes = 0;
        searcher.seldepth = 0;
        searcher.best = null;
        searcher.ponder = null;
        searcher.pv_len = 0;
        searcher.counter.value.store(0, .monotonic);

        searcher.position = searcher.shared.root.*;
        searcher.states[0] = searcher.position.state.*;
        searcher.position.state = &searcher.states[0];

        move_generation.generateLegalMoves(searcher.position, &searcher.root_moves);

        @memset(&searcher.pv_len, 0);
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
                break; // no legal moves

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

    /// Stub for the root of alpha-beta. Replace with the real search; it must set `pv` and
    /// `pv_len` on success, and `try` every recursive call.
    fn rootSearch(searcher: *Searcher, depth: u32) SearchError!Score {
        _ = depth;
        try searcher.countNode();

        // TODO: alpha-beta over `root_moves`.
        return .{ .cp = 0 };
    }

    /// Call once per node. Publishes the count and polls for stop every 1024 nodes.
    fn countNode(searcher: *Searcher) SearchError!void {
        searcher.nodes += 1;
        if (searcher.nodes % 1024 != 0) return;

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
            .pv = searcher.pv[0..searcher.pv_len],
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
