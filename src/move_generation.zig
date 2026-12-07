//! Legal move generation. Moves are legal by construction: pins, checks and king safety are handled while generating,
//! so there is no make-and-test filtering step. This relies on the `Position` invariants for blockers, checkers and
//! threats, and on the en passant square only being set when a legal en passant capture exists.

const std = @import("std");

const pollock = @import("pollock");

const bitboard = pollock.bitboard;
const dir = pollock.direction;

const Bitboard = bitboard.Bitboard;
const Castling = pollock.Castling;
const Color = pollock.Color;
const Direction = dir.Direction;
const Move = pollock.Move;
const MoveList = pollock.MoveList;
const Piece = pollock.Piece;
const Position = pollock.Position;
const Rank = pollock.Rank;
const Square = pollock.Square;

/// Selects which legal moves `generateLegalMoves` produces.
pub const GenerationType = enum {
    /// All legal moves when in check.
    evasions,
    /// Captures, including en passant and promotions by capture, plus queen promotions by push.
    captures,
    /// All legal moves. Generates evasions if in check.
    all,
};

/// Appends the legal moves of the side to move in `position` to `moves`, as selected by `generation_type`. The list
/// must have enough room for all moves. `evasions` requires the side to move to be in check, `captures` requires that
/// it is not.
///
/// Castling moves are encoded as "king takes own rook", see `Position.doMove`.
pub fn generateLegalMoves(
    position: *Position,
    moves: *MoveList,
    comptime generation_type: GenerationType,
) void {
    const checkers = position.checkers();

    if (generation_type == .all and checkers != bitboard.empty) {
        generateLegalMoves(position, moves, .evasions);
        return;
    }

    std.debug.assert((generation_type == .evasions) == (checkers != bitboard.empty));

    const us = position.sideToMove();
    const them = us.opposite();
    const king_square = position.kingSquare(us);

    // In double check only the king can move.
    if (generation_type != .evasions or !bitboard.popcountGreaterThanOne(checkers)) {
        // Destinations for the non-king pieces. Pins are handled by each generator.
        const target: Bitboard = switch (generation_type) {
            // Capture the checker or block its line (`between` includes the checker and excludes the king).
            .evasions => bitboard.between(king_square, bitboard.lsb(checkers)),
            .captures => position.colorOccupancy(them),
            .all => ~position.colorOccupancy(us),
        };

        // The pawn generator needs the color at compile time, `inline else` instantiates it for both.
        switch (us) {
            inline else => |color| generatePawnMoves(position, moves, target, color, generation_type),
        }

        inline for ([_]Piece.Type{ .knight, .bishop, .rook, .queen }) |piece_type|
            generateMoves(position, moves, target, us, piece_type);
    }

    // The king is not restricted to the evasion target: it may escape to any square not occupied by its own pieces.
    const king_target: Bitboard = switch (generation_type) {
        .evasions, .all => ~position.colorOccupancy(us),
        .captures => position.colorOccupancy(them),
    };

    // `allThreats` includes defended pieces and sees through our king, so the king can neither capture a defended
    // piece nor step back along the line of a checking slider.
    const king_moves = bitboard.baseAttacks(.king, king_square) & king_target;
    appendMoves(moves, king_moves & ~position.allThreats(), king_square);

    // Castling is never legal in check, and `all` has already handed that case over to `evasions`.
    const castling_rights = position.castlingRights();

    if (generation_type == .all and castling_rights.hasAny(Castling.all)) {
        for ([_]bool{ true, false }) |kingside| {
            const castle: Castling = .right(us, kingside);

            if (!castling_rights.hasAny(castle) or position.castlingObstructed(castle))
                continue;

            const rook_square = position.castlingRookSquare(castle);
            const dest: Square = .relative(if (kingside) .g1 else .c1, us);

            // No square the king crosses or lands on may be attacked (`between` includes `dest`).
            const path_attacked = bitboard.between(king_square, dest) & position.allThreats() != bitboard.empty;

            // In Chess960 a rook that is pinned along the back rank shields the king. Castling moves it away and
            // exposes the king to the pinning slider, which `allThreats` cannot see because the rook is still there.
            const pinned_rook = position.blockers(us) & rook_square.bitboard() != bitboard.empty;

            if (!path_attacked and !pinned_rook)
                moves.append(.castle(king_square, rook_square));
        }
    }
}

/// Appends the legal moves of the knights, bishops, rooks or queens of `us` to `moves`, limited to the destinations in
/// `target`.
fn generateMoves(
    position: *const Position,
    moves: *MoveList,
    target: Bitboard,
    us: Color,
    comptime piece_type: Piece.Type,
) void {
    std.debug.assert(piece_type != .pawn and piece_type != .king);

    const occupancy = position.totalOccupancy();
    const pieces = position.pieceOccupancy(us, piece_type);
    const pinned = position.blockers(us);

    var unpinned_pieces = pieces & ~pinned;

    while (unpinned_pieces != bitboard.empty) {
        const src = bitboard.popLsb(&unpinned_pieces);
        const attacks = bitboard.attacks(.fromType(piece_type), src, occupancy) & target;

        appendMoves(moves, attacks, src);
    }

    // A pinned knight can never move, so only sliders need the pinned pass.
    if (comptime piece_type != .knight) {
        const king_square = position.kingSquare(us);

        var pinned_pieces = pieces & pinned;

        while (pinned_pieces != bitboard.empty) {
            const src = bitboard.popLsb(&pinned_pieces);
            const attacks = bitboard.attacks(.fromType(piece_type), src, occupancy) & target;

            // A pinned slider may only move along the line through its king. That includes capturing the pinner.
            const safe_attacks = attacks & bitboard.line(king_square, src);

            appendMoves(moves, safe_attacks, src);
        }
    }
}

/// Appends a normal move from `src` to each square in `attacks`.
fn appendMoves(
    moves: *MoveList,
    attacks: Bitboard,
    src: Square,
) void {
    var attacks_left = attacks;

    while (attacks_left != bitboard.empty)
        moves.append(.normal(src, bitboard.popLsb(&attacks_left)));
}

/// Appends the legal pawn moves of `us` to `moves`, including promotions and en passant. `target` is only read for
/// evasions, where it holds the squares that resolve the check.
///
/// Directions are relative to the side: `forward` is north for white and south for black, and `right` is east for white
/// and west for black. So a capture to the right runs along the a1-h8 diagonal for both colors, and a capture to the
/// left along the a8-h1 antidiagonal.
fn generatePawnMoves(
    position: *const Position,
    moves: *MoveList,
    target: Bitboard,
    comptime us: Color,
    comptime generation_type: GenerationType,
) void {
    const them = us.opposite();
    const forward = if (us == .white) dir.north else dir.south;
    const forward_twice = 2 * forward;
    const right = if (us == .white) dir.east else dir.west;
    const left = -right;
    const forward_right = forward + right;
    const forward_left = forward + left;
    const single_push_rank = Rank.@"3".relative(us); // Rank a pawn lands on after a single push from its start rank.
    const promotion_rank = Rank.@"7".relative(us); // Rank pawns promote from.

    const king_square = position.kingSquare(us);
    const pinned = position.blockers(us);

    // A pinned pawn may only push along the king's file.
    const can_push = ~pinned | king_square.file().bitboard();
    const pawns = position.pieceOccupancy(us, .pawn);

    const regular_pawns = pawns & ~promotion_rank.bitboard();
    const empty_squares = ~position.totalOccupancy();

    // Captures-only generation skips pushes, but still gets queen promotions below.
    if (comptime generation_type != .captures) {
        var single_pushes = bitboard.shift(regular_pawns & can_push, forward) & empty_squares;

        // Derived before masking with `target`: the intermediate square only has to be empty.
        var double_pushes = bitboard.shift(single_pushes & single_push_rank.bitboard(), forward) & empty_squares;

        if (comptime generation_type == .evasions) {
            single_pushes &= target;
            double_pushes &= target;
        }

        appendPawnMoves(moves, single_pushes, forward);
        appendPawnMoves(moves, double_pushes, forward_twice);
    }

    // A pinned pawn may only capture along its pin line, which is the king's diagonal or antidiagonal.
    const can_capture_right = ~pinned | bitboard.diagonal(king_square);
    const can_capture_left = ~pinned | bitboard.antidiagonal(king_square);

    // In check, the only piece a pawn may capture directly is the checker.
    const enemies = if (comptime generation_type == .evasions) position.checkers() else position.colorOccupancy(them);
    const promotion_pawns = pawns & promotion_rank.bitboard();

    if (promotion_pawns != bitboard.empty) {
        var promotion_captures_right = bitboard.shift(promotion_pawns & can_capture_right, forward_right) & enemies;
        var promotion_captures_left = bitboard.shift(promotion_pawns & can_capture_left, forward_left) & enemies;
        var promotion_pushes = bitboard.shift(promotion_pawns & can_push, forward) & empty_squares;

        if (comptime generation_type == .evasions)
            promotion_pushes &= target;

        while (promotion_captures_right != bitboard.empty)
            appendPromotions(moves, bitboard.popLsb(&promotion_captures_right), forward_right, true, generation_type);

        while (promotion_captures_left != bitboard.empty)
            appendPromotions(moves, bitboard.popLsb(&promotion_captures_left), forward_left, true, generation_type);

        while (promotion_pushes != bitboard.empty)
            appendPromotions(moves, bitboard.popLsb(&promotion_pushes), forward, false, generation_type);
    }

    // Regular captures.
    const captures_right = bitboard.shift(regular_pawns & can_capture_right, forward_right) & enemies;
    const captures_left = bitboard.shift(regular_pawns & can_capture_left, forward_left) & enemies;

    appendPawnMoves(moves, captures_right, forward_right);
    appendPawnMoves(moves, captures_left, forward_left);

    // En passant. The square is only set if a legal capture exists, but the attackers still have to be filtered by
    // pins, because a different pawn may be the one that makes it legal.
    if (position.enPassantSquare()) |en_passant_square| {
        // `step(forward)` is the square the pushed pawn came from. If the evasion line crosses it, the push gave a
        // discovered check, which en passant cannot resolve. Otherwise the checker is the pushed pawn itself.
        if (generation_type == .evasions and (target & en_passant_square.step(forward).bitboard() != bitboard.empty))
            return;

        std.debug.assert(en_passant_square.rank() == Rank.@"6".relative(us));

        // Our pawns that attack the target square, subject to pins. Shifting the target back gives the pawn squares.
        const en_passant_bb = en_passant_square.bitboard();
        const attackers_right = can_capture_right & bitboard.shift(en_passant_bb, -forward_right);
        const attackers_left = can_capture_left & bitboard.shift(en_passant_bb, -forward_left);
        var en_passant_attackers = regular_pawns & (attackers_right | attackers_left);

        std.debug.assert(en_passant_attackers != bitboard.empty);

        while (en_passant_attackers != bitboard.empty)
            moves.append(.enPassant(bitboard.popLsb(&en_passant_attackers), en_passant_square));
    }
}

/// Appends a normal move to each square in `attacks`, with the src being the dest moved back by `direction`.
fn appendPawnMoves(
    moves: *MoveList,
    attacks: Bitboard,
    comptime direction: Direction,
) void {
    var pawns_left = attacks;

    while (pawns_left != bitboard.empty) {
        const dest = bitboard.popLsb(&pawns_left);
        const src = dest.step(-direction);

        moves.append(.normal(src, dest));
    }
}

/// Appends the promotions to `dest`, with the src being `dest` moved back by `direction`. Queen
/// promotions are always generated. Underpromotions are generated if `generation_type` is not `captures`, or if
/// `capture` is set.
fn appendPromotions(
    moves: *MoveList,
    dest: Square,
    comptime direction: Direction,
    comptime capture: bool,
    comptime generation_type: GenerationType,
) void {
    const src = dest.step(-direction);

    moves.append(.promotion(src, dest, .queen));

    if (generation_type != .captures or capture) {
        moves.append(.promotion(src, dest, .rook));
        moves.append(.promotion(src, dest, .bishop));
        moves.append(.promotion(src, dest, .knight));
    }
}
