const std = @import("std");

const pollock = @import("pollock");
const Engine = pollock.Engine;
const info = pollock.info;
const movegen = pollock.movegen;
const Move = pollock.Move;
const Position = pollock.Position;

const Uci = @This();

const Tokens = std.mem.TokenIterator(u8, .any);

engine: Engine,
cli_args: []const [:0]const u8,

reader: *std.Io.Reader,
writer: *std.Io.Writer,

pub fn create(
    cli_args: []const [:0]const u8,
    reader: *std.Io.Reader,
    writer: *std.Io.Writer,
) Uci {
    return .{
        .engine = .create(),
        .cli_args = cli_args,
        .reader = reader,
        .writer = writer,
    };
}

pub fn loop(uci: *Uci) !void {
    const reader = uci.reader;
    const writer = uci.writer;

    var command: []u8 = undefined;

    var cli_buffer: [65536]u8 = undefined;
    var cli_writer: std.Io.Writer = .fixed(&cli_buffer);
    for (uci.cli_args[1..], 1..) |argument, i| {
        if (i != 0)
            try cli_writer.writeByte(' ');

        try cli_writer.writeAll(argument);
    }

    while (true) {
        if (uci.cli_args.len <= 1)
            command = try reader.takeDelimiter('\n') orelse break;

        var tokens = std.mem.tokenizeAny(u8, command, " \t\r");
        const token = tokens.next() orelse continue;

        if (std.mem.eql(u8, token, "uci")) {
            //info.engine(true)
            try writer.writeAll("id name " ++ "dev" ++ "\n");
            try uci.writeOptions(writer);
            try writer.writeAll("uciok\n");
        } else if (std.mem.eql(u8, token, "isready")) {
            try writer.writeAll("readyok");
        } else if (std.mem.eql(u8, token, "setoption")) {
            // TODO: uci.setOption(tokens);
        } else if (std.mem.eql(u8, token, "ucinewgame")) {
            // TODO: uci.engine.newGame();
        } else if (std.mem.eql(u8, token, "position")) {
            // TODO: uci.position(tokens);
        } else if (std.mem.eql(u8, token, "go")) {
            // TODO: uci.go(tokens);
        } else if (std.mem.eql(u8, token, "stop")) {
            // TODO: uci.engine.stop();
        } else if (std.mem.eql(u8, token, "ponderhit")) {
            // TODO
        } else if (std.mem.eql(u8, token, "quit")) {
            // TODO: uci.engine.quit();
            break;
        } else if (std.mem.eql(u8, token, "bench")) {
            // TODO
        } else if (std.mem.eql(u8, token, "speedtest")) {
            // TODO
        } else if (std.mem.eql(u8, token, "eval")) {
            // TODO: uci.evaluate();
        } else if (std.mem.eql(u8, token, "fen")) {
            // TODO: uci.printFen();
        } else if (std.mem.eql(u8, token, "print")) {
            // TODO: uci.printPosition();
        } else if (std.mem.eql(u8, token, "compiler")) {
            // TODO: try writer.writeAll(info.compiler());
        } else if (std.mem.eql(u8, token, "license") or std.mem.eql(u8, token, "--license")) {
            // TODO: try writer.writeAll(info.license());
        } else if (std.mem.eql(u8, token, "help") or std.mem.eql(u8, token, "--help")) {
            // TODO: try writer.writeAll(info.help());
        }

        if (uci.cli_args.len > 1)
            break;
    }
}

fn writeOptions(uci: *Uci, writer: *std.Io.Writer) !void {
    for (uci.engine.options.values()) |option|
        try writer.print("option {f}\n", .{option});
}

// fn setOption(uci: *Uci, tokens: Tokens) void {}
