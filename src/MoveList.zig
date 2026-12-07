const std = @import("std");

const pollock = @import("pollock");

const Move = pollock.Move;

const MoveList = @This();

const max_moves = 256;
const capacity = max_moves;

items: [max_moves]Move = undefined,
len: usize = 0,

pub fn append(moves: *MoveList, move: Move) void {
    std.debug.assert(moves.len < capacity);

    moves.items[moves.len] = move;
    moves.len += 1;
}

pub fn slice(moves: *const MoveList) []const Move {
    return moves.items[0..moves.len];
}

pub fn clear(moves: *MoveList) void {
    moves.len = 0;
}
