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

options: std.StaticStringMap(Option),

pub fn create() Engine {
    var engine: Engine = undefined;

    engine.options = .initComptime(.{
        .{ "hash", Option{
            .option_type = .spin,
            .name = "Hash",
            .default_value = "16",
            .current_value = "16",
            .min = 1,
            .max = std.math.maxInt(i64),
        } },
        .{ "clear hash", Option{
            .option_type = .button,
            .name = "Clear Hash",
        } },
        .{ "threads", Option{
            .option_type = .spin,
            .name = "Threads",
            .default_value = "1",
            .current_value = "1",
            .min = 1,
            .max = 1,
        } },
        .{ "move overhead", Option{
            .option_type = .spin,
            .name = "Move Overhead",
            .default_value = "10",
            .current_value = "10",
            .min = 0,
            .max = 5000,
        } },
        .{ "uci_chess960", Option{
            .option_type = .check,
            .name = "UCI_Chess960",
            .default_value = "false",
            .current_value = "false",
        } },
    });

    return engine;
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

pub const Option = struct {
    option_type: Type,
    name: []const u8,
    default_value: ?[]const u8 = null,
    current_value: ?[]const u8 = null,

    min: ?i64 = null,
    max: ?i64 = null,

    variations: ?[]const []const u8 = null,

    pub const Type = enum {
        check,
        spin,
        combo,
        button,
        string,
    };

    /// Writes the option as a UCI option, without the trailing newline.
    pub fn format(option: Option, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("name {s} type {s}", .{ option.name, @tagName(option.option_type) });

        if (option.default_value) |default|
            try writer.print(" default {s}", .{default});

        if (option.min) |min|
            try writer.print(" min {d}", .{min});

        if (option.max) |max|
            try writer.print(" max {d}", .{max});

        if (option.variations) |variations| {
            for (variations) |variation|
                try writer.print(" var {s}", .{variation});
        }
    }
};
