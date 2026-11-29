const std = @import("std");
const Io = std.Io;

const pollock = @import("pollock");
const Uci = pollock.Uci;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), init.io, &stdout_buffer);
    const stdout = &stdout_file_writer.interface;

    var stdin_buffer: [65536]u8 = undefined;
    var stdin_file_reader: Io.File.Reader = .init(.stdin(), init.io, &stdin_buffer);
    const stdin = &stdin_file_reader.interface;

    var uci: Uci = .create(args, stdin, stdout);
    try uci.loop();
}
