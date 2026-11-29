// time_manager.zig
const std = @import("std");

const pollock = @import("pollock");
const Color = pollock.Color;

/// The time-related arguments of a `go` command. All times are in microseconds.
pub const Clock = struct {
    /// Remaining time per color. Null if the GUI did not send it.
    time: std.EnumArray(Color, ?u64) = .initFill(null),
    increment: std.EnumArray(Color, u64) = .initFill(0),
    move_time: ?u64 = null,
    moves_to_go: ?u64 = null,

    /// Returns whether the command asked for any time-limited search.
    pub fn isTimed(clock: Clock, us: Color) bool {
        return clock.move_time != null or clock.time.get(us) != null;
    }
};

/// Soft and hard time limits of one search, in microseconds measured from the start of the search.
pub const Budget = struct {
    /// Do not start another iteration after this. May be exceeded by an iteration already in progress.
    soft_us: u64,
    /// Abort immediately after this.
    hard_us: u64,
};

pub const TimeManager = struct {
    /// Safety margin for communication latency, in microseconds.
    move_overhead: u64,

    /// Returns the budget for `us` to move, or null if the search is not time-limited.
    pub fn budget(tm: TimeManager, clock: Clock, us: Color, game_ply: usize) ?Budget {
        if (!clock.isTimed(us)) return null;

        // A fixed move time is both the soft and the hard limit.
        if (clock.move_time) |move_time| {
            const limit = move_time -| tm.move_overhead;
            return .{ .soft_us = limit, .hard_us = limit };
        }

        const remaining = clock.time.get(us).?;
        const increment = clock.increment.get(us);

        // Expected number of moves still to play. With no hint, assume the game ends around move 60.
        const moves_left: u64 = clock.moves_to_go orelse
            @max(20, 60 -| @as(u64, @intCast(game_ply / 2)));
        const divisor = @max(moves_left, 1);

        const base = remaining / divisor + increment / 2;

        // Never plan to use more than most of the clock, minus the overhead.
        const usable = remaining -| tm.move_overhead;
        const soft = @min(base, usable * 8 / 10);
        const hard = @min(soft * 3, usable * 8 / 10);

        return .{ .soft_us = soft, .hard_us = @max(hard, soft) };
    }
};
