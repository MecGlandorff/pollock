const std = @import("std");

const pollock = @import("pollock");
// const Options = pollock.Options;
// const Position = pollock.Position;
// const search = pollock.search;
// const TimeManager = pollock.TimeManager;

const Engine = @This();

// time_manager: TimeManager,
// root_position: Position,
// states: [150]Position.State,
// state_count: usize,
// stop_requested: std.atomic.Value(bool),
// search_thread: ?std.Thread,
// output: Output,

options: Options = .{},

pub const Options = struct {
    hash: Spin = .{ .min = 1, .max = std.math.maxInt(i32), .default = 16, .value = 16 },
    threads: Spin = .{ .min = 1, .max = 1, .default = 1, .value = 1 },
    move_overhead: Spin = .{ .min = 0, .max = 5000, .default = 10, .value = 10 },
    chess960: Check = .{ .default = false, .value = false },
    clear_hash: Button = .{},
    // Examples of the new types; keep, rename or drop as needed.

    pub const Spin = struct { min: i64, max: i64, default: i64, value: i64 };
    pub const Check = struct { default: bool, value: bool };
    pub const Button = struct {};

    /// `default` and `value` are indices into `vars`.
    pub const Combo = struct {
        vars: []const []const u8,
        default: usize,
        value: usize,

        pub fn get(combo: Combo) []const u8 {
            return combo.vars[combo.value];
        }
    };

    pub const String = struct {
        pub const max_len = 255;

        default: []const u8,
        buffer: [max_len]u8,
        len: usize,

        pub fn init(comptime default: []const u8) String {
            std.debug.assert(default.len <= max_len);

            var string: String = .{ .default = default, .buffer = undefined, .len = default.len };
            @memcpy(string.buffer[0..default.len], default);

            return string;
        }

        pub fn get(string: *const String) []const u8 {
            return string.buffer[0..string.len];
        }
    };

    const names = .{
        .hash = "Hash",
        .threads = "Threads",
        .move_overhead = "Move Overhead",
        .chess960 = "UCI_Chess960",
        .clear_hash = "Clear Hash",
        .style = "Style",
        .syzygy_path = "SyzygyPath",
    };

    pub fn write(options: *const Options, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        inline for (@typeInfo(Options).@"struct".field_names) |field_name| {
            const name = @field(names, field_name);
            const option = @field(options, field_name);

            switch (@TypeOf(option)) {
                Spin => try writer.print(
                    "option name {s} type spin default {d} min {d} max {d}\n",
                    .{ name, option.default, option.min, option.max },
                ),
                Check => try writer.print("option name {s} type check default {}\n", .{ name, option.default }),
                Button => try writer.print("option name {s} type button\n", .{name}),
                Combo => {
                    try writer.print("option name {s} type combo default {s}", .{ name, option.vars[option.default] });

                    for (option.vars) |variation|
                        try writer.print(" var {s}", .{variation});

                    try writer.writeByte('\n');
                },
                String => try writer.print(
                    "option name {s} type string default {s}\n",
                    .{ name, if (option.default.len == 0) "<empty>" else option.default },
                ),
                else => unreachable,
            }
        }
    }

    pub const SetError = error{
        UnknownOption,
        InvalidValue,
        OutOfRange,
    };

    pub fn set(
        options: *Options,
        name: []const u8,
        value: ?[]const u8,
    ) SetError!void {
        inline for (@typeInfo(Options).@"struct".field_names) |field_name| {
            if (std.ascii.eqlIgnoreCase(name, @field(names, field_name))) {
                const option = &@field(options, field_name);

                switch (@TypeOf(option.*)) {
                    Spin => {
                        const text = value orelse return error.InvalidValue;

                        const v = std.fmt.parseInt(i64, text, 10) catch return error.InvalidValue;
                        if (v < option.min or v > option.max)
                            return error.OutOfRange;

                        option.value = v;
                    },
                    Check => {
                        const text = value orelse return error.InvalidValue;

                        option.value = if (std.mem.eql(u8, text, "true"))
                            true
                        else if (std.mem.eql(u8, text, "false"))
                            false
                        else
                            return error.InvalidValue;
                    },
                    Button => {},
                    Combo => {
                        const text = value orelse return error.InvalidValue;

                        for (option.vars, 0..) |variation, i| {
                            if (std.ascii.eqlIgnoreCase(text, variation)) {
                                option.value = i;
                                break;
                            }
                        } else return error.InvalidValue;
                    },
                    String => {
                        const text = value orelse return error.InvalidValue;

                        const new = if (std.mem.eql(u8, text, "<empty>")) "" else text;
                        if (new.len > String.max_len)
                            return error.OutOfRange;

                        @memcpy(option.buffer[0..new.len], new);
                        option.len = new.len;
                    },
                    else => comptime unreachable,
                }

                return;
            }
        }

        return error.UnknownOption;
    }
};

pub fn create() Engine {
    return .{ .options = .{} };
}

// /// Starts searching on a new thread. Any previous search is stopped and joined first.
// pub fn startSearch(engine: *Engine) !void {
//     engine.stopAndWait();
//     engine.stop_requested.store(false, .monotonic);
//     engine.search_thread = try std.Thread.spawn(.{}, search.searchThread, .{engine});
// }

// /// Asks the search to stop. Does not wait for it.
// pub fn stop(engine: *Engine) void {
//     engine.stop_requested.store(true, .monotonic);
// }

// /// Stops the search and waits until its thread has exited.
// pub fn stopAndWait(engine: *Engine) void {
//     engine.stop();
//     if (engine.search_thread) |thread| thread.join();
//     engine.search_thread = null;
// }

// /// Serializes writes to stdout between the UCI thread and the search thread.
// pub const Output = struct {
//     writer: *std.Io.Writer,
//     mutex: std.Thread.Mutex = .{},

//     pub fn print(output: *Output, comptime fmt: []const u8, args: anytype) void {
//         output.mutex.lock();
//         defer output.mutex.unlock();
//         output.writer.print(fmt, args) catch return;
//         output.writer.flush() catch return;
//     }
// };
