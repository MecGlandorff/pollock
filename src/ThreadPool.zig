const std = @import("std");

const pollock = @import("pollock");
const search = pollock.search;
const Searcher = search.Searcher;

const ThreadPool = @This();

io: std.Io,
allocator: std.mem.Allocator,
shared: *search.Shared,

mutex: std.Io.Mutex = .init,
wake: std.Io.Condition = .init, // workers wait here for work or quit
idle: std.Io.Condition = .init, // broadcast whenever `active` drops

/// Bumped once per `go`; a worker runs when it sees a generation it hasn't served yet.
generation: u64 = 0,
active: usize = 0, // workers still inside the current search
quit: bool = false,

workers: []Worker = &.{},

pub const Worker = struct {
    pool: *ThreadPool,
    thread: std.Thread,
    searcher: Searcher,
};

pub const ResizeError = error{OutOfMemory} || std.Thread.SpawnError;

pub fn init(
    io: std.Io,
    allocator: std.mem.Allocator,
    shared: *search.Shared,
) ThreadPool {
    return .{
        .io = io,
        .allocator = allocator,
        .shared = shared,
    };
}

/// Only call while no search is running. On failure the pool is left empty (`workers.len == 0`).
pub fn resize(pool: *ThreadPool, count: usize) ResizeError!void {
    std.debug.assert(count >= 1);

    pool.shutdown();

    pool.quit = false;
    pool.generation = 0; // fresh workers start at `served = 0`

    const workers = try pool.allocator.alloc(Worker, count);
    errdefer pool.allocator.free(workers);

    const counters = try pool.allocator.alloc(search.Counter, count);
    errdefer pool.allocator.free(counters);
    @memset(counters, .{});

    var spawned: usize = 0;
    errdefer pool.stopWorkers(workers[0..spawned]);

    for (workers, 0..) |*worker, id| {
        worker.pool = pool;
        worker.searcher.init(id, pool.shared, &counters[id]);
        worker.thread = try .spawn(.{}, run, .{worker});

        spawned += 1;
    }

    pool.workers = workers;
    pool.shared.counters = counters;
}

pub fn shutdown(pool: *ThreadPool) void {
    pool.stopWorkers(pool.workers);

    pool.allocator.free(pool.workers);
    pool.allocator.free(pool.shared.counters);

    pool.workers = undefined;
    pool.shared.counters = undefined;
}

fn stopWorkers(pool: *ThreadPool, workers: []Worker) void {
    pool.mutex.lockUncancelable(pool.io);

    pool.quit = true;
    pool.wake.broadcast(pool.io);

    pool.mutex.unlock(pool.io);

    for (workers) |*worker|
        worker.thread.join();
}

/// Wakes every worker for one search. Returns immediately.
pub fn wakeWorkers(pool: *ThreadPool) void {
    // The previous search may still be in its tail (worker 0 printing `bestmove`).
    pool.waitIdle();

    pool.mutex.lockUncancelable(pool.io);

    pool.generation += 1;
    pool.active = pool.workers.len;
    pool.wake.broadcast(pool.io);

    pool.mutex.unlock(pool.io);
}

/// Blocks until every worker has left the current search, `bestmove` included.
pub fn waitIdle(pool: *ThreadPool) void {
    pool.mutex.lockUncancelable(pool.io);

    while (pool.active != 0)
        pool.idle.waitUncancelable(pool.io, &pool.mutex);

    pool.mutex.unlock(pool.io);
}

/// For worker 0: blocks until every other worker has finished.
fn waitHelpers(pool: *ThreadPool) void {
    pool.mutex.lockUncancelable(pool.io);

    while (pool.active > 1)
        pool.idle.waitUncancelable(pool.io, &pool.mutex);

    pool.mutex.unlock(pool.io);
}

fn run(worker: *Worker) void {
    const pool = worker.pool;
    const shared = pool.shared;

    var served: u64 = 0;

    while (true) {
        {
            pool.mutex.lockUncancelable(pool.io);
            defer pool.mutex.unlock(pool.io);

            while (pool.generation == served and !pool.quit)
                pool.wake.waitUncancelable(pool.io, &pool.mutex);

            if (pool.quit)
                return;

            served = pool.generation; // Increased by UCI thread.
        }

        // Search without holding the lock.
        worker.searcher.iterativeDeepening();

        if (worker.searcher.id == 0) {
            // Main worker finished (time, depth or stop): stop helpers, wait for them to park,
            // and only then report, so nobody is still touching the TT or counters.
            shared.stop.store(true, .release);
            pool.waitHelpers();
            shared.searching.store(false, .release);

            worker.searcher.report();
        }

        pool.mutex.lockUncancelable(pool.io);

        pool.active -= 1;
        pool.idle.broadcast(pool.io);

        pool.mutex.unlock(pool.io);
    }
}
