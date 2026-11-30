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
    for (uci.cli_args[1..], 0..) |argument, i| {
        if (i != 0)
            try cli_writer.writeByte(' ');

        try cli_writer.writeAll(argument);
    }

    command = cli_writer.buffered();

    const CommandType = enum {
        uci,
        isready,
        setoption,
        ucinewgame,
        position,
        go,
        stop,
        ponderhit,
        quit,
        bench,
        speedtest,
        eval,
        fen,
        print,
        compiler,
        license,
        @"--license",
        help,
        @"--help",
    };

    while (true) {
        if (uci.cli_args.len <= 1)
            command = try reader.takeDelimiter('\n') orelse break;

        var tokens = std.mem.tokenizeAny(u8, command, " \t\r");
        const token = tokens.next() orelse continue;

        const command_type = std.meta.stringToEnum(CommandType, token) orelse continue;

        switch (command_type) {
            .uci => {
                try writer.writeAll(info.engine_uci ++ "\n");
                try uci.writeOptions();
                try writer.writeAll("uciok\n");
            },
            .isready => {
                try writer.writeAll("readyok\n");
            },
            .setoption => {
                try uci.setOption(&tokens);
            },
            .ucinewgame => {
                // TODO: uci.engine.newGame();
            },
            .position => {
                // TODO: uci.position(tokens);
            },
            .go => {
                // TODO: uci.go(tokens);
            },
            .stop => {
                // TODO: uci.engine.stop();
            },
            .ponderhit => {
                // TODO
            },
            .quit => {
                // TODO: stop before quitting.
                break;
            },
            .bench => {
                // TODO
            },
            .speedtest => {
                // TODO
            },
            .eval => {
                // TODO: uci.evaluate();
            },
            .fen => {
                // TODO: uci.printFen();
            },
            .print => {
                // TODO: uci.printPosition();
            },
            .compiler => {
                // TODO: try writer.writeAll(info.compiler());
            },
            .license, .@"--license" => {
                // TODO: try writer.writeAll(info.license());
            },
            .help, .@"--help" => {
                // TODO: try writer.writeAll(info.help());
            },
        }

        try writer.flush();

        if (uci.cli_args.len > 1)
            break;
    }
}

fn infoString(uci: *const Uci, comptime format: []const u8, arguments: anytype) !void {
    try uci.writer.print("info_string " ++ format ++ "\n", arguments);
}

fn writeOptions(uci: *const Uci) !void {
    try uci.engine.options.write(uci.writer);
}

fn setOption(uci: *Uci, tokens: *Tokens) !void {
    if (!std.mem.eql(u8, tokens.next() orelse return, "name"))
        return;

    // The name may span several tokens (e.g. "Clear Hash"); join them with single spaces.
    var name_buffer: [128]u8 = undefined;
    var name_writer: std.Io.Writer = .fixed(&name_buffer);
    var value: ?[]const u8 = null;

    while (tokens.next()) |token| {
        if (std.mem.eql(u8, token, "value")) {
            value = std.mem.trimEnd(u8, tokens.rest(), " \t\r");
            break;
        }

        if (name_writer.buffered().len != 0)
            name_writer.writeByte(' ') catch return uci.infoString("option name too long", .{});

        name_writer.writeAll(token) catch return uci.infoString("option name too long", .{});
    }

    const name = name_writer.buffered();

    uci.engine.options.set(name, value) catch |err|
        try uci.infoString("setoption '{s}' failed: {s}", .{ name, @errorName(err) });
}
