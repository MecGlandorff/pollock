const std = @import("std");

const pollock = @import("pollock");
const Piece = pollock.Piece;
const Square = pollock.Square;

/// A move packed into 16 bits:
///
///     Bits 0-5:   dest square,
///     Bits 6-11:  src square,
///     Bits 12-13: move type,
///     Bits 14-15: promotion piece type (knight to queen).
///
/// Castling is encoded as the king moving onto its own rook (src is the king square, dest is the rook
/// square), in both standard and Chess960 mode. `print` converts it to the king's two-square move in standard mode.
pub const Move = packed struct(u16) {
    dest: Square = .a1,
    src: Square = .a1,
    kind: Kind = .normal,
    /// Only meaningful for promotions, otherwise always `.knight` so equal moves compare equal.
    promotion_piece: Promotion = .knight,

    /// The null move, with src equal to dest. No legal move looks like this.
    pub const null_move: Move = .{};

    pub const Kind = enum(u2) {
        normal = 0,
        promotion,
        castle,
        en_passant,
    };

    pub const Promotion = enum(u2) {
        knight = 0,
        bishop,
        rook,
        queen,
    };

    /// Returns whether `move` is the null move.
    pub inline fn isNull(move: Move) bool {
        return move.src == move.dest;
    }

    /// Creates a move from `src` to `dest` with `kind` and `promotion_piece`.
    pub inline fn create(src: Square, dest: Square, kind: Kind, promotion_piece: Promotion) Move {
        std.debug.assert(src != dest);

        return .{
            .src = src,
            .dest = dest,
            .kind = kind,
            .promotion_piece = promotion_piece,
        };
    }

    /// Creates a normal move from `src` to `dest`.
    pub inline fn normal(src: Square, dest: Square) Move {
        return create(src, dest, .normal, .knight);
    }

    /// Creates an en passant capture from `src` to `dest`.
    pub inline fn enPassant(src: Square, dest: Square) Move {
        return create(src, dest, .en_passant, .knight);
    }

    /// Creates a castle move as the king on `king_square` moving onto its castling rook on `rook_square`.
    pub inline fn castle(king_square: Square, rook_square: Square) Move {
        return create(king_square, rook_square, .castle, .knight);
    }

    /// Creates a promotion from `src` to `dest` into `promotion_piece`.
    pub inline fn promotion(src: Square, dest: Square, promotion_piece: Promotion) Move {
        return create(src, dest, .promotion, promotion_piece);
    }

    /// Returns the piece type that `move` promotes to. Only valid for promotions.
    pub inline fn promotionType(move: Move) Piece.Type {
        return @fromBackingInt(@as(Piece.Type.TypeInt, @backingInt(move.promotion_piece)) + 1);
    }

    /// Returns the UCI character of the promotion piece (`n`, `b`, `r`, `q`). Only valid for promotions.
    pub inline fn promotionChar(move: Move) u8 {
        return switch (move.promotion_piece) {
            .knight => 'n',
            .bishop => 'b',
            .rook => 'r',
            .queen => 'q',
        };
    }

    /// Writes `move` in UCI notation. Castling is written as the king capturing its own rook if `chess960` is set,
    /// otherwise as the king moving two squares.
    pub fn print(move: Move, chess960: bool, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        std.debug.assert(!move.isNull());

        const src = move.src;
        const dest: Square = if (move.kind == .castle and !chess960)
            .fromCoords(if (src.less(move.dest)) .g else .c, src.rank())
        else
            move.dest;

        try writer.print("{s}{s}", .{ @tagName(src), @tagName(dest) });

        if (move.kind == .promotion)
            try writer.writeByte(move.promotionChar());
    }
};
