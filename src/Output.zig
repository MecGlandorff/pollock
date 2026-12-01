//! The single owner of the protocol output stream. Every complete logical block
//! (one `info` line, the option list, ...) is written between `lock` and `unlock`.

const std = @import("std");

const Output = @This();

mutex: std.Io.Mutex = .init,
writer: *std.Io.Writer,
io: std.Io,

pub fn init(writer: *std.Io.Writer, io: std.Io) Output {
    return .{ .writer = writer, .io = io };
}

/// Returns the writer with the lock held. Must be paired with `unlock`.
pub fn lock(output: *Output) *std.Io.Writer {
    output.mutex.lockUncancelable(output.io);

    return output.writer;
}

/// Flushes while still holding the lock, then releases it. A failed flush (e.g. the GUI closed
/// the pipe) is ignored; the reader side will see EOF and shut the engine down.
pub fn unlock(output: *Output) void {
    output.writer.flush() catch {};
    output.mutex.unlock(output.io);
}

/// One-shot convenience for a single line.
pub fn print(output: *Output, comptime fmt: []const u8, args: anytype) void {
    const writer = output.lock();
    defer output.unlock();

    writer.print(fmt, args) catch {};
}
