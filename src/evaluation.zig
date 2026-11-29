// evaluation.zig
const std = @import("std");

const pollock = @import("pollock");
const Piece = pollock.Piece;
const Position = pollock.Position;

pub const Value = i32;

const piece_values: std.EnumArray(Piece.Type, Value) = .init(.{
    .pawn = 100,
    .knight = 320,
    .bishop = 330,
    .rook = 500,
    .queen = 900,
    .king = 0,
});

/// Returns the material balance of `position` from the point of view of the side to move.
pub fn evaluate(position: *const Position) Value {
    var score: Value = 0;

    for (std.enums.values(Piece.Type)) |piece_type| {
        const white: Value = @popCount(position.pieceOccupancy(.white, piece_type));
        const black: Value = @popCount(position.pieceOccupancy(.black, piece_type));
        score += piece_values.get(piece_type) * (white - black);
    }

    return if (position.sideToMove() == .white) score else -score;
}
