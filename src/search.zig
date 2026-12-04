const std = @import("std");

const pollock = @import("pollock");
const move_generation = pollock.move_generation;

const Limits = pollock.Limits;
const Move = pollock.Move;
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

    // tt: TranspositionTable,
};

/// Per-thread search state. Initialized in place and never moved.
pub const Searcher = struct {
    id: usize,
    shared: *Shared,
    counter: *Counter,

    position: Position,
    states: [max_search_depth]Position.State,
    root_moves: move_generation.MoveList,

    nodes: u64,
    seldepth: u32,
    best: ?Move,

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
            .root_moves = undefined,
            .nodes = 0,
            .seldepth = 0,
            .best = null,
        };
    }

    /// Runs on the worker's own thread, so the root copies happen in parallel.
    fn prepare(searcher: *Searcher) void {
        searcher.nodes = 0;
        searcher.seldepth = 0;
        searcher.best = null;
        searcher.counter.value.store(0, .monotonic);

        // TODO: copy the root position, then copy its State into `searcher.states[0]` and point
        // the position at that, so no state storage is shared with the engine or other workers.
        searcher.position = searcher.shared.root.*;
        // TODO: generate root_moves.
    }

    /// Iterative deepening. Runs on every worker.
    pub fn iterativeDeepening(searcher: *Searcher) void {
        searcher.prepare();

        // TODO: loop until depth limit / `shared.stop`.
        // - every ~1024 nodes: counter.value.store(nodes, .monotonic) and check shared.stop
        // - worker 0 only: check the time, and after each completed depth call listener.onInfo
        // - worker 0 only, `go infinite` / `go ponder`: wait for stop before returning
    }

    /// Worker 0 only, after all helpers have parked.
    pub fn report(searcher: *Searcher) void {
        const listener = searcher.shared.listener;

        listener.onBestMove(listener.context, searcher.best, null);
    }
};
