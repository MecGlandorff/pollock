const std = @import("std");

const pollock = @import("pollock");

const move_gen = pollock.move_generation;

const Move = pollock.Move;
const MoveList = pollock.MoveList;
const Position = pollock.Position;

/// Counts the leaf nodes at `depth`. Bulk-counts at depth 1.
pub fn perft(position: *Position, depth: u8) u64 {
    if (depth == 0)
        return 1;

    var moves: MoveList = .{};
    move_gen.generateLegalMoves(position, &moves, .all);

    if (depth == 1)
        return moves.slice().len;

    var nodes: u64 = 0;
    for (moves.slice()) |move| {
        var next_state: Position.State = undefined;

        position.doMove(move, &next_state);
        nodes += perft(position, depth - 1);
        position.undoMove(move);
    }

    return nodes;
}

/// Like `perft`, but writes the node count of every root move to `writer`, one per line.
/// `writeMove` formats a move (castling notation depends on UCI_Chess960, so the caller owns it).
/// Returns the total.
pub fn divide(
    position: *Position,
    depth: u8,
    writer: *std.Io.Writer,
    context: anytype,
    comptime writeMove: fn (@TypeOf(context), *std.Io.Writer, Move) std.Io.Writer.Error!void,
) std.Io.Writer.Error!u64 {
    if (depth == 0)
        return 1; // Nothing to divide.

    var moves: MoveList = .{};
    move_gen.generateLegalMoves(position, &moves, .all);

    var total: u64 = 0;
    for (moves.slice()) |move| {
        var next_state: Position.State = undefined;

        position.doMove(move, &next_state);
        const count = perft(position, depth - 1);
        position.undoMove(move);

        try writeMove(context, writer, move);
        try writer.print(": {d}\n", .{count});
        try writer.flush();

        total += count;
    }

    return total;
}
