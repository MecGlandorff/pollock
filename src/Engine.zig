const std = @import("std");

const pollock = @import("pollock");
const Limits = pollock.Limits;
const Move = pollock.Move;
const Position = pollock.Position;
const search = pollock.search;
const ThreadPool = pollock.ThreadPool;
const ZobristKey = pollock.ZobristKey;

const Engine = @This();

/// The root plus up to 100 plies before it: enough for the 100-ply draw rule.
pub const max_state_history = 100 + 1;

allocator: std.mem.Allocator,
pool: ThreadPool,
shared: search.Shared,

root_position: Position,
/// Ring buffer of game states. `states[head]` is the root's state; older ones are reached
/// through `previous` links.
states: [max_state_history]Position.State,
state_head: usize,

options: Options,

pub fn init(
    engine: *Engine,
    allocator: std.mem.Allocator,
    io: std.Io,
) !void {
    engine.* = .{
        .allocator = allocator,
        .pool = .init(io, allocator, &engine.shared),
        .shared = .{ .root = &engine.root_position },
        .root_position = undefined,
        .states = undefined,
        .state_head = 0,
        .options = .{},
    };

    engine.setStartPosition();

    try engine.pool.resize(@intCast(engine.options.threads.value));
}

pub fn setFen(engine: *Engine, fen: []const u8) ![]const u8 {
    engine.state_head = 0;
    return try engine.root_position.setFen(&engine.states[0], fen, engine.options.chess960.value);
}

pub fn setStartPosition(engine: *Engine) void {
    engine.state_head = 0;
    engine.root_position.setStartPosition(&engine.states[0]);
}

pub fn setKiwipetePosition(engine: *Engine) void {
    engine.state_head = 0;
    engine.root_position.setKiwipetePosition(&engine.states[0]);
}

/// For each move of `position ... moves ...`. Must not be called while searching.
pub fn applyMove(engine: *Engine, move: Move) void {
    const next = (engine.state_head + 1) % max_state_history;

    // `doMove` links `next.previous` to the old root, then `next` becomes the root.
    engine.root_position.doMove(move, &engine.states[next]);
    engine.state_head = next;

    engine.root_position.plies_since_start = @min(engine.root_position.plies_since_start, 100);
}

pub fn deinit(engine: *Engine) void {
    engine.stop();
    engine.pool.shutdown();
}

pub const GoError = error{ AlreadySearching, NoWorkers };

pub fn go(engine: *Engine, limits: Limits, listener: search.Listener) GoError!void {
    if (engine.shared.searching.load(.acquire))
        return GoError.AlreadySearching;

    if (engine.pool.workers.len == 0)
        return GoError.NoWorkers;

    engine.shared.limits = limits;
    engine.shared.listener = listener;
    engine.shared.stop.store(false, .release);
    engine.shared.searching.store(true, .release);
    engine.pool.wakeWorkers();
}

/// Asks the search to stop and blocks until `bestmove` has been reported.
pub fn stop(engine: *Engine) void {
    engine.shared.stop.store(true, .release);
    engine.pool.waitIdle();
}

/// Blocks until the current search ends on its own.
pub fn wait(engine: *Engine) void {
    engine.pool.waitIdle();
}

pub const SetOptionError = Options.SetError || ThreadPool.ResizeError || error{SearchRunning};

pub fn setOption(engine: *Engine, name: []const u8, value: ?[]const u8) SetOptionError!void {
    // Resizing the TT or the pool under live workers is a data race.
    if (engine.shared.searching.load(.acquire))
        return SetOptionError.SearchRunning;

    switch (try engine.options.set(name, value)) {
        // .hash => try engine.tt.resize(@intCast(engine.options.hash.value)),
        // .clear_hash => engine.tt.clear(),
        .threads => try engine.pool.resize(@intCast(engine.options.threads.value)),
        else => {},
    }
}

pub const Options = struct {
    hash: Spin = .{ .min = 1, .max = std.math.maxInt(i32), .default = 16, .value = 16 },
    clear_hash: Button = .{},
    threads: Spin = .{ .min = 1, .max = 1, .default = 1, .value = 1 },
    move_overhead: Spin = .{ .min = 0, .max = 5000, .default = 10, .value = 10 },
    chess960: Check = .{ .default = false, .value = false },

    /// One tag per option, derived from the fields above.
    pub const Id = std.meta.FieldEnum(Options);

    pub const Spin = struct { min: i64, max: i64, default: i64, value: i64 };
    pub const Check = struct { default: bool, value: bool };
    pub const Button = struct {};

    /// `default` and `value` are indices into `variations`.
    pub const Combo = struct {
        variations: []const []const u8,
        default: usize,
        value: usize,

        pub fn get(combo: Combo) []const u8 {
            return combo.variations[combo.value];
        }
    };

    pub const String = struct {
        pub const max_length = 255;

        default: []const u8,
        buffer: [max_length]u8,
        length: usize,

        pub fn init(comptime default: []const u8) String {
            std.debug.assert(default.len <= max_length);

            var string: String = .{ .default = default, .buffer = undefined, .length = default.len };
            @memcpy(string.buffer[0..default.len], default);

            return string;
        }

        pub fn get(string: *const String) []const u8 {
            return string.buffer[0..string.len];
        }
    };

    /// UCI names. A missing entry is a compile error in `write` and `set`.
    const names = .{
        .hash = "Hash",
        .clear_hash = "Clear Hash",
        .threads = "Threads",
        .move_overhead = "Move Overhead",
        .chess960 = "UCI_Chess960",
    };

    /// Writes every option as a UCI `option ...` line.
    pub fn write(options: *const Options, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        inline for (@typeInfo(Options).@"struct".field_names) |field_name| {
            const name = @field(names, field_name);
            const option = &@field(options, field_name);

            try writer.writeAll("option name " ++ name ++ " ");

            switch (@TypeOf(option.*)) {
                Spin => try writer.print(
                    "type spin default {d} min {d} max {d}\n",
                    .{ option.default, option.min, option.max },
                ),
                Check => try writer.print("type check default {}\n", .{option.default}),
                Button => try writer.writeAll("type button\n"),
                Combo => {
                    try writer.print("type combo default {s}", .{option.variations[option.default]});

                    for (option.variations) |variation|
                        try writer.print(" var {s}", .{variation});

                    try writer.writeByte('\n');
                },
                String => try writer.print(
                    "type string default {s}\n",
                    .{if (option.default.len == 0) "<empty>" else option.default},
                ),
                else => comptime unreachable,
            }
        }
    }

    pub const SetError = error{ UnknownOption, InvalidValue, OutOfRange };

    /// Handles `setoption name <name> [value <value>]`, matching names case-insensitively.
    /// Returns which option changed so the caller can run its side effects.
    pub fn set(
        options: *Options,
        name: []const u8,
        value: ?[]const u8,
    ) SetError!Id {
        inline for (@typeInfo(Options).@"struct".field_names) |field_name| {
            if (std.ascii.eqlIgnoreCase(name, @field(names, field_name))) {
                const option = &@field(options, field_name);

                switch (@TypeOf(option.*)) {
                    Spin => {
                        const text = value orelse
                            return error.InvalidValue;

                        const v = std.fmt.parseInt(i64, text, 10) catch
                            return error.InvalidValue;

                        if (v < option.min or v > option.max)
                            return error.OutOfRange;

                        option.value = v;
                    },
                    Check => {
                        const text = value orelse
                            return error.InvalidValue;

                        option.value = if (std.mem.eql(u8, text, "true"))
                            true
                        else if (std.mem.eql(u8, text, "false"))
                            false
                        else
                            return error.InvalidValue;
                    },
                    Button => {},
                    Combo => {
                        const text = value orelse
                            return error.InvalidValue;

                        for (option.variations, 0..) |variation, i| {
                            if (std.ascii.eqlIgnoreCase(text, variation)) {
                                option.value = i;
                                break;
                            }
                        } else return error.InvalidValue;
                    },
                    String => {
                        const text = value orelse
                            return error.InvalidValue;

                        const new = if (std.mem.eql(u8, text, "<empty>")) "" else text;
                        if (new.len > String.max_len)
                            return error.OutOfRange;

                        @memcpy(option.buffer[0..new.len], new);
                        option.length = new.len;
                    },
                    else => comptime unreachable,
                }

                return @field(Id, field_name);
            }
        }

        return error.UnknownOption;
    }
};
