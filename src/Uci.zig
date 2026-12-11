const std = @import("std");

const pollock = @import("pollock");
const info = pollock.info;
const move_generation = pollock.move_generation;
const perft_mod = pollock.perft;
const search = pollock.search;

const Engine = pollock.Engine;
const Limits = pollock.Limits;
const Move = pollock.Move;
const MoveList = pollock.MoveList;
const Output = pollock.Output;
const Square = pollock.Square;

const Uci = @This();

const Tokens = std.mem.TokenIterator(u8, .any);

engine: Engine,
cli_args: []const [:0]const u8,

reader: *std.Io.Reader,
output: *Output,

pub fn init(
    uci: *Uci,
    allocator: std.mem.Allocator,
    io: std.Io,
    cli_args: []const [:0]const u8,
    reader: *std.Io.Reader,
    output: *Output,
) !void {
    uci.* = .{
        .engine = undefined,
        .cli_args = cli_args,
        .reader = reader,
        .output = output,
    };

    try uci.engine.init(allocator, io);
}

pub fn deinit(uci: *Uci) void {
    uci.engine.deinit(); // stops the search and joins the pool
}

/// `uci` must not move while `loop` runs: the engine's search thread holds a pointer to it.
pub fn loop(uci: *Uci) !void {
    const reader = uci.reader;

    var command: []const u8 = undefined;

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
        perft,
        divide,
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
                const writer = uci.output.lock();
                defer uci.output.unlock();

                try writer.writeAll(info.engine_uci ++ "\n");
                try uci.engine.options.write(writer);
                try writer.writeAll("uciok\n");
            },
            .isready => uci.output.print("readyok\n", .{}),
            .setoption => uci.setOption(&tokens),
            .ucinewgame => {
                // TODO: uci.engine.newGame();
            },
            .position => uci.position(&tokens),
            .go => uci.go(&tokens),
            .stop => uci.engine.stop(),
            .ponderhit => {
                // TODO
            },
            .quit => break,
            .perft => uci.perft(&tokens, false),
            .divide => uci.perft(&tokens, true),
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
                const writer = uci.output.lock();
                defer uci.output.unlock();

                try uci.engine.root_position.writeFen(writer);
                try writer.writeByte('\n');
            },
            .print => uci.output.print("{f}\n", .{&uci.engine.root_position}),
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

        // In CLI mode (`pollock go ...`), run one command and let its search finish.
        if (uci.cli_args.len > 1) {
            uci.engine.wait();
            break;
        }
    }
}

fn setOption(uci: *Uci, tokens: *Tokens) void {
    if (!std.mem.eql(u8, tokens.next() orelse return, "name"))
        return;

    var name_buffer: [128]u8 = undefined;
    var name_writer: std.Io.Writer = .fixed(&name_buffer);
    var value: ?[]const u8 = null;

    while (tokens.next()) |token| {
        if (std.mem.eql(u8, token, "value")) {
            value = std.mem.trimEnd(u8, tokens.rest(), " \t\r");
            break;
        }

        if (name_writer.buffered().len != 0)
            name_writer.writeByte(' ') catch
                return uci.infoString("option name too long", .{});

        name_writer.writeAll(token) catch
            return uci.infoString("option name too long", .{});
    }

    const name = name_writer.buffered();

    uci.engine.setOption(name, value) catch |err|
        uci.infoString("setoption '{s}' failed: {s}", .{ name, @errorName(err) });
}

fn go(uci: *Uci, tokens: *Tokens) void {
    const limits = parseLimits(uci, tokens);

    uci.engine.go(limits, uci.listener()) catch |err|
        uci.infoString("go failed: {s}", .{@errorName(err)});
}

fn parseLimits(uci: *Uci, tokens: *Tokens) Limits {
    const Keyword = enum {
        wtime,
        btime,
        winc,
        binc,
        movestogo,
        movetime,
        depth,
        nodes,
        mate,
        infinite,
        ponder,
        searchmoves,
    };

    var limits: Limits = .{};

    while (tokens.next()) |token| {
        const keyword = std.meta.stringToEnum(Keyword, token) orelse continue;
        switch (keyword) {
            .wtime => limits.wtime = uci.nextNumber(tokens, token),
            .btime => limits.btime = uci.nextNumber(tokens, token),
            .winc => limits.winc = uci.nextNumber(tokens, token),
            .binc => limits.binc = uci.nextNumber(tokens, token),
            .movestogo => limits.movestogo = narrow(u32, uci.nextNumber(tokens, token)),
            .movetime => limits.movetime = uci.nextNumber(tokens, token),
            .depth => limits.depth = if (narrow(u32, uci.nextNumber(tokens, token))) |depth|
                @min(depth, search.max_search_depth)
            else
                null,
            .nodes => limits.nodes = uci.nextNumber(tokens, token),
            .mate => limits.mate = narrow(u32, uci.nextNumber(tokens, token)),
            .infinite => limits.infinite = true,
            .ponder => limits.ponder = true,
            .searchmoves => break, // TODO
        }
    }

    return limits;
}

/// Reads the next token as a non-negative number. Negative values (some GUIs send a negative
/// `wtime` when flagging) clamp to 0. Reports and returns null on garbage.
fn nextNumber(uci: *Uci, tokens: *Tokens, keyword: []const u8) ?u64 {
    const text = tokens.next() orelse {
        uci.infoString("{s}: missing value", .{keyword});
        return null;
    };

    const value = std.fmt.parseInt(i64, text, 10) catch {
        uci.infoString("{s}: invalid value '{s}'", .{ keyword, text });
        return null;
    };

    return @intCast(@max(value, 0));
}

fn narrow(comptime T: type, value: ?u64) ?T {
    const v = value orelse return null;

    return @intCast(@min(v, std.math.maxInt(T)));
}

fn infoString(
    uci: *Uci,
    comptime fmt: []const u8,
    args: anytype,
) void {
    uci.output.print("info string " ++ fmt ++ "\n", args);
}

fn listener(uci: *Uci) search.Listener {
    return .{ .context = uci, .onInfo = onInfo, .onBestMove = onBestMove };
}

fn onInfo(context: *anyopaque, search_info: *const search.Info) void {
    const uci: *Uci = @ptrCast(@alignCast(context));

    const writer = uci.output.lock();
    defer uci.output.unlock();

    uci.printInfo(writer, search_info) catch {};
}

fn printInfo(
    uci: *const Uci,
    writer: *std.Io.Writer,
    search_info: *const search.Info,
) !void {
    try writer.print("info depth {d} seldepth {d} score ", .{ search_info.depth, search_info.seldepth });
    switch (search_info.score) {
        .cp => |cp| try writer.print("cp {d}", .{cp}),
        .mate => |moves| try writer.print("mate {d}", .{moves}),
    }

    const nps = search_info.nodes * 1000 / @max(search_info.time_ms, 1);
    try writer.print(
        " nodes {d} nps {d} hashfull {d} time {d} pv",
        .{ search_info.nodes, nps, search_info.hashfull, search_info.time_ms },
    );

    for (search_info.pv) |move| {
        try uci.writeMove(writer, move);
        try writer.writeByte(' ');
    }

    try writer.writeByte('\n');
}

fn onBestMove(
    context: *anyopaque,
    best: ?Move,
    ponder: ?Move,
) void {
    const uci: *Uci = @ptrCast(@alignCast(context));

    const writer = uci.output.lock();
    defer uci.output.unlock();

    uci.printBestMove(writer, best, ponder) catch {};
}

fn printBestMove(
    uci: *const Uci,
    writer: *std.Io.Writer,
    best: ?Move,
    ponder: ?Move,
) !void {
    try writer.writeAll("bestmove ");

    if (best) |move|
        try uci.writeMove(writer, move)
    else
        try writer.writeAll("0000");

    if (ponder) |move| {
        try writer.writeAll(" ponder ");
        try uci.writeMove(writer, move);
    }

    try writer.writeByte('\n');
}

/// Writes "<move>" in UCI notation. Castling notation depends on UCI_Chess960, so this is
/// protocol logic and lives here, not in the engine.
fn writeMove(
    uci: *const Uci,
    writer: *std.Io.Writer,
    move: Move,
) !void {
    std.debug.assert(!move.isNull());

    const src = move.src;
    const dest: Square = if (move.kind == .castle and !uci.engine.options.chess960.value)
        .fromCoords(if (src.less(move.dest)) .g else .c, src.rank())
    else
        move.dest;

    try writer.print("{s}{s}", .{ @tagName(src), @tagName(dest) });

    if (move.kind == .promotion)
        try writer.writeByte(move.promotionChar());
}

/// `perft N` and `divide N`. Runs on the input thread, so `stop` can't interrupt it.
fn perft(uci: *Uci, tokens: *Tokens, divide: bool) void {
    if (uci.engine.shared.searching.load(.acquire))
        return uci.infoString("perft: search running", .{});

    const depth = uci.nextNumber(tokens, if (divide) "divide" else "perft") orelse return;

    uci.runPerft(@intCast(@min(depth, search.max_search_depth)), divide);
}

fn runPerft(uci: *Uci, depth: u8, do_divide: bool) void {
    var pos = uci.engine.root_position;
    var state = pos.state.*;
    pos.state = &state;

    const writer = uci.output.lock();
    defer uci.output.unlock();

    const nodes = if (do_divide)
        perft_mod.divide(&pos, depth, writer, uci, writeMove) catch return
    else
        perft_mod.perft(&pos, depth);

    writer.print("Nodes searched: {d}\n", .{nodes}) catch {};
}

/// `position [startpos | fen <fen>] [moves <move>...]`. Falls back to the start position on error, since a
/// half-applied command would leave the engine without a valid root.
fn position(uci: *Uci, tokens: *Tokens) void {
    if (uci.engine.shared.searching.load(.acquire))
        return uci.infoString("position: search running", .{});

    uci.setPosition(tokens) catch |err| {
        uci.engine.setStartPosition();
        uci.infoString("position failed: {s}", .{@errorName(err)});
    };
}

fn setPosition(uci: *Uci, tokens: *Tokens) !void {
    const engine = &uci.engine;
    const kind = tokens.next() orelse return error.ExpectedStartKiwiOrFen;

    if (std.mem.eql(u8, kind, "startpos")) {
        engine.setStartPosition();
    } else if (std.mem.eql(u8, kind, "kiwipete")) {
        engine.setKiwipetePosition();
    } else if (std.mem.eql(u8, kind, "fen")) {
        // `setFen` needs the raw text and returns what follows the FEN, so re-tokenize from there.
        const rest = try engine.setFen(std.mem.trimEnd(u8, tokens.rest(), " \t\r"));
        tokens.* = std.mem.tokenizeAny(u8, rest, " \t\r");
    } else {
        return error.ExpectedStartKiwiOrFen;
    }

    const keyword = tokens.next() orelse return;
    if (!std.mem.eql(u8, keyword, "moves"))
        return error.ExpectedMoves;

    while (tokens.next()) |text|
        engine.applyMove(uci.findMove(text) orelse return error.IllegalMove);
}

/// Returns the legal move that `writeMove` writes as `text`. Reusing `writeMove` means both castling notations work.
fn findMove(uci: *Uci, text: []const u8) ?Move {
    var moves: MoveList = .{};
    move_generation.generateLegalMoves(&uci.engine.root_position, &moves, .all);

    for (moves.slice()) |move| {
        var buffer: [5]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);

        uci.writeMove(&writer, move) catch unreachable;

        if (std.mem.eql(u8, writer.buffered(), text))
            return move;
    }

    return null;
}
