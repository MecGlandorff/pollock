//! A chess position: piece placement, side to move, castling and en passant state, plus a linked history of `State`s
//! so moves can be undone and repetitions detected. Supports standard chess and Chess960.

const std = @import("std");

const pollock = @import("pollock");

const bitboard = pollock.bitboard;
const direction = pollock.direction;
const zobrist = pollock.zobrist;

const Bitboard = bitboard.Bitboard;
const Castling = pollock.Castling;
const Color = pollock.Color;
const File = pollock.File;
const Move = pollock.Move;
const Piece = pollock.Piece;
const Rank = pollock.Rank;
const Square = pollock.Square;
const ZobristKey = zobrist.ZobristKey;

const Position = @This();

/// Current state. Points into caller-owned storage, see `doMove`.
state: *State,
board: std.EnumArray(Square, ?Piece),
type_occupancy: std.EnumArray(Piece.Type, Bitboard),
color_occupancy: std.EnumArray(Color, Bitboard),
/// Rights revoked when a piece moves from or to the square (king and castling rook squares only).
castling_rights_mask: std.EnumArray(Square, Castling),
/// Indexed by `Castling.index()`. Only valid for rights that exist in the position.
castling_rook_square: [Castling.count]Square,
/// Indexed by `Castling.index()`. Only valid for rights that exist in the position.
castling_path: [Castling.count]Bitboard,
/// Plies since the start of the game, derived from the FEN fullmove number. Only used to write the fullmove number.
game_ply: usize,
/// Plies played since this position was set up. Bounds how far back the state history can be walked.
plies_since_start: usize,
side_to_move: Color,
chess960: bool,

/// The standard starting position.
pub const start_fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";

/// "Kiwipete", a common perft test position with plenty of castling, captures, pins and en passant.
pub const kiwipete_fen = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1";

/// Per-move state that cannot be recomputed on undo, or is expensive to.
pub const State = struct {
    /// The state before the last move, or `null` for the state created by `setFen`.
    previous_state: ?*State,
    /// Opponent pieces giving check to the side to move.
    checkers: Bitboard,
    /// Pieces of either color that are the only piece between an opposing slider and the king of the indexed color.
    blockers: std.EnumArray(Color, Bitboard),
    /// Squares attacked by the opponent, per piece type. Only valid if `all_threats` is not empty (see `allThreats`).
    threats: std.EnumArray(Piece.Type, Bitboard),
    /// Union of `threats`, or empty if they have not been computed yet.
    all_threats: Bitboard,
    castling_rights: Castling,
    /// The piece captured by the move that led to this state (for en passant, the pawn), or `null`. Castling is not a
    /// capture.
    captured_piece: ?Piece,
    /// Only set if a legal en passant capture exists (see `enPassantCapturePossible`).
    en_passant_square: ?Square,
    zobrist_key: ZobristKey,
    halfmove_clock: u32,
    /// Number of earlier occurrences of this position in the linked history.
    repetition: i32,
};

/// Returns the square of the king of `color` in `position`.
pub fn kingSquare(position: *const Position, color: Color) Square {
    std.debug.assert(@popCount(position.pieceOccupancy(color, .king)) == 1);

    return bitboard.lsb(position.pieceOccupancy(color, .king));
}

/// Returns the piece on `square` in `position`, or `null` if no piece is present.
pub fn onSquare(position: *const Position, square: Square) ?Piece {
    return position.board.get(square);
}

/// Returns the occupancy of `piece_type` in `position`.
pub fn typeOccupancy(position: *const Position, piece_type: Piece.Type) Bitboard {
    return position.type_occupancy.get(piece_type);
}

/// Returns the occupancy of `color` in `position`.
pub fn colorOccupancy(position: *const Position, color: Color) Bitboard {
    return position.color_occupancy.get(color);
}

/// Returns the occupancy of the pieces of `piece_type` and `color` in `position`.
pub fn pieceOccupancy(
    position: *const Position,
    color: Color,
    piece_type: Piece.Type,
) Bitboard {
    return position.colorOccupancy(color) & position.typeOccupancy(piece_type);
}

/// Returns the total occupancy in `position`.
pub fn totalOccupancy(position: *const Position) Bitboard {
    return position.colorOccupancy(.white) | position.colorOccupancy(.black);
}

/// Returns the castling rights revoked by a move from or to `square` in `position`.
pub fn castlingRightsMask(position: *const Position, square: Square) Castling {
    return position.castling_rights_mask.get(square);
}

/// Returns the rook square of the `castling_right` in `position`.
pub fn castlingRookSquare(position: *const Position, castling_right: Castling) Square {
    return position.castling_rook_square[castling_right.index()];
}

/// Returns the squares that must be empty to castle with `castling_right` in `position`.
pub fn castlingPath(position: *const Position, castling_right: Castling) Bitboard {
    return position.castling_path[castling_right.index()];
}

/// Returns the number of plies played since `position` was set up.
pub fn pliesSinceStart(position: *const Position) usize {
    return position.plies_since_start;
}

/// Returns the color of the side to move in `position`.
pub fn sideToMove(position: *const Position) Color {
    return position.side_to_move;
}

/// Returns the opponent pieces that give check to the side to move in `position`.
pub fn checkers(position: *const Position) Bitboard {
    return position.state.checkers;
}

/// Returns the pieces of either color that are the only piece between an opposing slider and the king of `color` in
/// `position`. Moving such a piece off the line exposes the king, so a blocker of the side to move is pinned, and a
/// blocker of the opponent gives a discovered check when it moves.
pub fn blockers(position: *const Position, color: Color) Bitboard {
    return position.state.blockers.get(color);
}

/// Returns the castling rights that are still available in `position`.
pub fn castlingRights(position: *const Position) Castling {
    return position.state.castling_rights;
}

/// Returns the piece captured by the last move, or `null` if it was not a capture. En passant returns the captured
/// pawn, castling returns `null`.
pub fn capturedPiece(position: *const Position) ?Piece {
    return position.state.captured_piece;
}

/// Returns the en passant target square of `position`, or `null` if there is none. The square is only set if the
/// side to move can legally capture there, so it can be `null` right after a double push.
pub fn enPassantSquare(position: *const Position) ?Square {
    return position.state.en_passant_square;
}

/// Returns the Zobrist key of `position`.
pub fn zobristKey(position: *const Position) ZobristKey {
    return position.state.zobrist_key;
}

/// Returns the number of plies since the last capture or pawn move, for the fifty-move rule.
pub fn halfmoveClock(position: *const Position) u32 {
    return position.state.halfmove_clock;
}

/// Returns whether any square on the castling path of `castling_right` in `position` is occupied. The castling king
/// and rook themselves are not part of the path. Attacked squares are not considered.
pub fn castlingObstructed(position: *const Position, castling_right: Castling) bool {
    return position.totalOccupancy() & position.castlingPath(castling_right) != bitboard.empty;
}

/// Returns the squares attacked by opponent pieces of `piece_type`, including squares of their own pieces they defend.
/// Sliders see through the king of the side to move. Computed on first use and cached in the state.
pub fn threats(position: *const Position, piece_type: Piece.Type) Bitboard {
    _ = position.allThreats();

    return position.state.threats.get(piece_type);
}

/// Returns the squares attacked by any opponent piece, as in `threats`.
pub fn allThreats(position: *const Position) Bitboard {
    // The cache lives in `state`, which is behind a pointer, so filling it is fine for a `*const Position`.
    // An empty result doubles as "not computed yet". That is unambiguous because a computed result is never empty:
    // the opponent king alone attacks at least three squares.
    if (position.state.all_threats == bitboard.empty)
        position.computeThreats();

    return position.state.all_threats;
}

/// Computes and caches the threats of the opponent of the side to move in the current state.
fn computeThreats(position: *const Position) void {
    const us = position.sideToMove();
    const them = us.opposite();

    // Removing our king makes sliders attack through its square, so it cannot step backwards along a check.
    const occupancy = position.totalOccupancy() ^ position.kingSquare(us).bitboard();

    var all = bitboard.empty;

    inline for (std.enums.values(Piece.Type)) |piece_type| {
        const piece_threats = position.attackedBy(them, piece_type, occupancy);
        position.state.threats.set(piece_type, piece_threats);
        all |= piece_threats;
    }

    position.state.all_threats = all;
}

/// Returns the squares attacked by the pieces of `piece_type` and `color`, with sliders blocked by `occupancy`.
fn attackedBy(
    position: *const Position,
    color: Color,
    comptime piece_type: Piece.Type,
    occupancy: Bitboard,
) Bitboard {
    if (comptime piece_type == .pawn) {
        // Pawn attacks are computed for the whole set at once, and need the color at compile time.
        return switch (color) {
            inline else => |c| bitboard.pawnAttacks(c, position.pieceOccupancy(c, .pawn)),
        };
    }

    var pieces = position.pieceOccupancy(color, piece_type);
    var result = bitboard.empty;

    while (pieces != bitboard.empty)
        result |= bitboard.attacks(.fromType(piece_type), bitboard.popLsb(&pieces), occupancy);

    return result;
}

/// Places `piece` on the empty `square` and updates the board and the occupancies. The Zobrist key is not touched, the
/// callers (`doMove` and `setFen`) maintain it themselves.
pub fn placePiece(
    position: *Position,
    piece: Piece,
    square: Square,
) void {
    std.debug.assert(position.onSquare(square) == null);

    const square_bb = square.bitboard();

    position.board.set(square, piece);
    position.type_occupancy.getPtr(piece.type).* |= square_bb;
    position.color_occupancy.getPtr(piece.color).* |= square_bb;
}

/// Removes the piece from the occupied `square`. Like `placePiece`, it leaves the Zobrist key alone.
fn removePiece(position: *Position, square: Square) void {
    const piece = position.onSquare(square).?;
    const square_bb = square.bitboard();

    position.board.set(square, null);
    position.type_occupancy.getPtr(piece.type).* ^= square_bb;
    position.color_occupancy.getPtr(piece.color).* ^= square_bb;
}

/// Replaces the piece on the occupied `square` with `piece`.
fn replacePiece(
    position: *Position,
    piece: Piece,
    square: Square,
) void {
    position.removePiece(square);
    position.placePiece(piece, square);
}

/// Moves the piece on `src` to the empty square `dest`.
fn movePiece(
    position: *Position,
    src: Square,
    dest: Square,
) void {
    std.debug.assert(src != dest);
    std.debug.assert(position.onSquare(dest) == null);

    // XOR clears the piece's bit on `src` and sets it on `dest` in one go.
    const bb = src.bitboard() | dest.bitboard();
    const piece = position.onSquare(src).?;

    position.board.set(src, null);
    position.board.set(dest, piece);
    position.type_occupancy.getPtr(piece.type).* ^= bb;
    position.color_occupancy.getPtr(piece.color).* ^= bb;
}

/// Plays a legal move. The caller owns one distinct state per ply until the move is undone.
///
/// Castling is encoded as "king takes own rook": `move.src` is the king square and `move.dest` the rook square.
pub fn doMove(
    position: *Position,
    move: Move,
    next_state: *State,
) void {
    std.debug.assert(!move.isNull());

    std.debug.assert(!move.isNull());

    var zobrist_key = position.zobristKey() ^ zobrist.side_to_move_key;

    // The new state starts as a copy of the fields that usually stay the same. The rest is set further down.
    next_state.en_passant_square = position.enPassantSquare();
    next_state.castling_rights = position.castlingRights();
    next_state.halfmove_clock = position.halfmoveClock() + 1;
    next_state.previous_state = position.state;
    // The cached threats belong to the previous position, so mark them as not computed.
    next_state.all_threats = bitboard.empty;
    position.state = next_state;

    position.plies_since_start += 1;
    position.game_ply += 1;

    const us = position.sideToMove();
    const them = us.opposite();
    var dest = move.dest;

    const captured_piece: ?Piece = switch (move.kind) {
        // The captured pawn is not on `dest`.
        .en_passant => .create(them, .pawn),
        // `dest` holds our own rook.
        .castle => null,
        else => position.onSquare(dest),
    };

    next_state.captured_piece = captured_piece;

    const src = move.src;
    var piece = position.onSquare(src).?;

    std.debug.assert(piece.color == us);
    std.debug.assert(move.kind != .en_passant or position.enPassantSquare() != null);

    if (move.kind == .castle) {
        std.debug.assert(piece == Piece.create(us, .king));

        // From here on, `dest` is the king's destination rather than the rook's square.
        const rook_dest, dest = position.doCastling(.do, us, src, move.dest);
        const rook: Piece = .create(us, .rook);

        zobrist_key ^= zobrist.pieceKey(rook, move.dest) ^ zobrist.pieceKey(rook, rook_dest);
    } else if (captured_piece) |capture| {
        var capture_square = dest;

        if (move.kind == .en_passant) {
            // The captured pawn stands behind the target square, as seen from the capturing side.
            capture_square = capture_square.step(if (us == .white) direction.south else direction.north);

            position.removePiece(capture_square);
        }

        zobrist_key ^= zobrist.pieceKey(capture, capture_square);

        next_state.halfmove_clock = 0;
    }

    // The previous en passant square is only valid for one ply. A new one may be set below.
    if (next_state.en_passant_square) |square| {
        zobrist_key ^= zobrist.enPassantKey(square.file());
        next_state.en_passant_square = null;
    }

    zobrist_key ^= zobrist.pieceKey(piece, src);

    if (piece.type == .pawn) {
        // A pawn moving two ranks changes the square index by exactly 16, i.e. only bit 4 flips.
        const double_push = @backingInt(src) ^ @backingInt(dest) == 16;

        // Only set the en passant square if the opponent can legally capture, so that positions that are the same for
        // all practical purposes get the same Zobrist key (needed for repetition detection).
        if (double_push) {
            const ep_square = src.step(if (us == .white) direction.north else direction.south);
            const attackers = position.pieceOccupancy(them, .pawn) & bitboard.baseAttacks(.forPawn(us), ep_square);

            // Cheap legality test based on the blockers of the opponent king from before the push. It relies on the
            // position before the push, so `setFen` cannot use it and uses `enPassantCapturePossible` instead.
            const legal = attackers != bitboard.empty and legal: {
                const king_square = position.kingSquare(them);
                const unpinned = ~next_state.previous_state.?.blockers.get(them);

                // If the pushed pawn was a blocker of the king and does not stay on the king's file, the push gives a
                // discovered check, and no en passant capture can resolve it.
                const no_discovery = (src.bitboard() & unpinned) != bitboard.empty or src.sameFile(king_square);

                // The capture is legal if some capturing pawn is not a blocker, or is a blocker that stays on its pin
                // line by moving to the en passant square. This also covers the case where both pawns leave a rank
                // shared with the king: the capturing pawn is then a blocker and not on that line.
                break :legal no_discovery and attackers & (unpinned | bitboard.line(ep_square, king_square)) != bitboard.empty;
            };

            // The two rules must agree. This keeps `doMove` and `setFen` consistent.
            std.debug.assert(legal == position.enPassantCapturePossible(them, ep_square));

            if (legal) {
                next_state.en_passant_square = ep_square;
                zobrist_key ^= zobrist.enPassantKey(ep_square.file());
            }
        } else if (move.kind == .promotion) {
            piece = .create(us, move.promotionType());
        }

        next_state.halfmove_clock = 0;
    }

    // For promotions this is the promoted piece, and for castling the king on its destination.
    zobrist_key ^= zobrist.pieceKey(piece, dest);

    var removed_rights = position.castlingRightsMask(src);
    const dest_rights = position.castlingRightsMask(dest);
    removed_rights.addRights(dest_rights);
    zobrist_key ^= zobrist.castleKey(next_state.castling_rights);
    next_state.castling_rights.removeRights(removed_rights);
    zobrist_key ^= zobrist.castleKey(next_state.castling_rights);

    // Castling already moved its pieces in `doCastling`. En passant already removed the captured pawn above.
    if (move.kind != .castle) {
        position.removePiece(src);

        if (captured_piece != null and move.kind != .en_passant) {
            position.replacePiece(piece, dest);
        } else {
            position.placePiece(piece, dest);
        }
    }

    next_state.checkers = position.computeCheckers(them);
    next_state.blockers.getPtr(us).* = position.computeBlockers(us);
    next_state.blockers.getPtr(them).* = position.computeBlockers(them);

    position.side_to_move = them;

    next_state.zobrist_key = zobrist_key;

    next_state.repetition = position.computeRepetition();
}

/// Takes back the last move and restores its saved state, including the parent attack cache. `move` must be the move
/// that was last played with `doMove`.
pub fn undoMove(position: *Position, move: Move) void {
    std.debug.assert(!move.isNull());
    std.debug.assert(position.state.previous_state != null);

    position.plies_since_start -= 1;
    position.game_ply -= 1;

    position.side_to_move = position.sideToMove().opposite();

    const src = move.src;
    const dest = move.dest;

    const us = position.sideToMove();
    const captured_piece = position.capturedPiece();

    if (move.kind == .castle) {
        std.debug.assert(captured_piece == null);

        _ = position.doCastling(.undo, us, src, dest);
    } else {
        const piece = position.onSquare(dest).?;
        std.debug.assert(piece.color == us);

        // For promotions this moves the promoted piece back, it is turned into a pawn again below.
        position.movePiece(dest, src);

        if (move.kind == .en_passant) {
            const square = dest.step(if (us == .white) direction.south else direction.north);

            position.placePiece(captured_piece.?, square);
        } else if (captured_piece) |capture| {
            position.placePiece(capture, dest);
        }

        if (move.kind == .promotion)
            position.replacePiece(.create(us, .pawn), src);
    }

    position.state = position.state.previous_state.?;
}

/// Moves the pieces for a castling move, or puts them back. `src` is the king square and `dest` the rook square of
/// the move. Returns the destination squares of the rook and the king (the squares they come from when undoing).
fn doCastling(
    position: *Position,
    comptime method: enum { do, undo },
    us: Color,
    src: Square,
    dest: Square,
) struct { Square, Square } {
    const kingside = src.less(dest);

    const rook_source = dest;
    const rook_destination = Square.relative(if (kingside) .f1 else .d1, us);
    const king_source = src;
    const king_destination = Square.relative(if (kingside) .g1 else .c1, us);

    // All pieces are removed before any is placed, because in Chess960 the destinations may be occupied by the other
    // castling piece, or the king or rook may not move at all.
    position.removePiece(if (method == .do) rook_source else rook_destination);
    position.removePiece(if (method == .do) king_source else king_destination);
    position.placePiece(.create(us, .rook), if (method == .do) rook_destination else rook_source);
    position.placePiece(.create(us, .king), if (method == .do) king_destination else king_source);

    return .{ rook_destination, king_destination };
}

/// Returns the pieces of the opponent of `color` that give check to the king of `color`.
fn computeCheckers(position: *const Position, color: Color) Bitboard {
    const king_square = position.kingSquare(color);
    const occupancy = position.totalOccupancy();
    const queens = position.typeOccupancy(.queen);

    const bishop_attacks, const rook_attacks = bitboard.bishopRookAttacks(king_square, occupancy);

    // Reverse lookup: attacks are computed from the king's square and intersected with the piece types. Pawn attacks
    // use `color`'s own direction, since a checking pawn stands where our pawn on the king square would attack.
    // No king term: a king can't give check.
    const attackers =
        (bitboard.baseAttacks(.forPawn(color), king_square) & position.typeOccupancy(.pawn)) |
        (bitboard.baseAttacks(.knight, king_square) & position.typeOccupancy(.knight)) |
        (bishop_attacks & (position.typeOccupancy(.bishop) | queens)) |
        (rook_attacks & (position.typeOccupancy(.rook) | queens));

    // Remove our own pieces.
    return attackers & position.colorOccupancy(color.opposite());
}

/// Returns the pieces of either color that are the only piece between an opposing slider and the king of `color`.
fn computeBlockers(position: *const Position, color: Color) Bitboard {
    const king_square = position.kingSquare(color);
    const queens = position.typeOccupancy(.queen);

    // Only sliders can pin. Candidates are the opposing sliders that would attack the king on an empty board.
    const bishop_pinners = bitboard.baseAttacks(.bishop, king_square) & (position.typeOccupancy(.bishop) | queens);
    const rook_pinners = bitboard.baseAttacks(.rook, king_square) & (position.typeOccupancy(.rook) | queens);
    var pinners = (bishop_pinners | rook_pinners) & position.colorOccupancy(color.opposite());

    // `between` includes the king's square, which is not a blocker.
    const blocker_mask = position.totalOccupancy() ^ king_square.bitboard();
    var blockers_bb = bitboard.empty;
    while (pinners != bitboard.empty) {
        const pinner_square = bitboard.popLsb(&pinners);
        const potential_blockers = bitboard.between(pinner_square, king_square) & blocker_mask;

        // Exactly one piece in between is a blocker. With none the king is in check, with two or more nothing is
        // pinned. Adding an empty set is harmless, so only the second case needs to be excluded.
        if (!bitboard.popcountGreaterThanOne(potential_blockers))
            blockers_bb |= potential_blockers;
    }

    return blockers_bb;
}

/// Returns whether a pawn of `capturer` can legally capture en passant on `target`, the square skipped by a double
/// push of the opposite color. The pushed pawn must already stand on the board.
///
/// A plain pawn-attack test is not enough, the capture must not leave the capturer's king attacked. This covers a
/// pinned capturer, a discovered check by the push, and the capture removing both pawns from a rank so that a slider
/// reaches the king along it.
///
/// This only needs the position after the push, which is all `setFen` has. `doMove` uses a cheaper test based on the
/// blockers from before the push, and asserts that both agree.
fn enPassantCapturePossible(position: *const Position, capturer: Color, target: Square) bool {
    const pusher = capturer.opposite();
    const pushed_bb = target.step(if (pusher == .white) direction.north else direction.south).bitboard();

    var candidates = position.pieceOccupancy(capturer, .pawn) & bitboard.baseAttacks(.forPawn(pusher), target);

    const king_square = position.kingSquare(capturer);
    const queens = position.typeOccupancy(.queen);

    while (candidates != bitboard.empty) {
        const from = bitboard.popLsb(&candidates);

        // Occupancy after the capture: the capturer lands on `target` and the pushed pawn is gone.
        const occupancy = (position.totalOccupancy() ^ from.bitboard() ^ pushed_bb) | target.bitboard();
        const bishop_attacks, const rook_attacks = bitboard.bishopRookAttacks(king_square, occupancy);

        // Same reverse lookup as in `computeCheckers`, except that the pushed pawn no longer counts as an attacker.
        const attackers =
            (bitboard.baseAttacks(.forPawn(capturer), king_square) & position.typeOccupancy(.pawn) & ~pushed_bb) |
            (bitboard.baseAttacks(.knight, king_square) & position.typeOccupancy(.knight)) |
            (bishop_attacks & (position.typeOccupancy(.bishop) | queens)) |
            (rook_attacks & (position.typeOccupancy(.rook) | queens));

        if (attackers & position.colorOccupancy(pusher) == bitboard.empty)
            return true;
    }

    return false;
}

/// Returns `0` if `position` has never occurred before. Otherwise returns the number of plies since the
/// previous occurrence, or negative that number if the previous occurrence was itself a repetition
/// (so the current one is a threefold).
fn computeRepetition(position: *const Position) i32 {
    // Walk back at most to the last irreversible move, and never past the start of the known
    // game history (a FEN may start with a non-zero halfmove clock).
    const end: usize = @min(position.halfmoveClock(), position.pliesSinceStart());

    if (end < 4)
        return 0; // A repetition needs at least 4 plies.

    const current_key = position.zobristKey();

    // Pre-step 2 plies, so the first loop iteration lands on 4 plies back.
    var state = position.state.previous_state.?.previous_state.?;

    // Only positions with the same side to move can be equal, so step in twos.
    var i: usize = 4;
    while (i <= end) : (i += 2) {
        state = state.previous_state.?.previous_state.?; // `i` plies back

        if (state.zobrist_key == current_key) {
            const distance: i32 = @intCast(i);
            return if (state.repetition == 0) distance else -distance;
        }
    }

    return 0;
}

/// Registers the castling right of `color` that uses the rook on `rook_source`. The king must be on the same rank as
/// the rook. Works for standard chess and Chess960 alike.
fn addCastlingRight(position: *Position, color: Color, rook_source: Square) void {
    const king_source = position.kingSquare(color);
    const kingside = king_source.less(rook_source);

    const right: Castling = .right(color, kingside);
    const index = right.index();

    position.state.castling_rights.addRights(right);

    // Moving the king or the rook, or capturing the rook, revokes the right.
    position.castling_rights_mask.getPtr(king_source).addRights(right);
    position.castling_rights_mask.getPtr(rook_source).addRights(right);
    position.castling_rook_square[index] = rook_source;

    // Castling always ends with the king on g1/c1 and the rook on f1/d1 (relative to `color`).
    const king_destination: Square = .relative(if (kingside) .g1 else .c1, color);
    const rook_destination: Square = .relative(if (kingside) .f1 else .d1, color);

    // Squares both pieces travel over or land on must be empty, except for the castling pieces themselves.
    // (`between` excludes its first argument and includes its second.)
    const travelled = bitboard.between(king_source, king_destination) | bitboard.between(rook_source, rook_destination);
    position.castling_path[index] = travelled & ~(king_source.bitboard() | rook_source.bitboard());
}

/// Errors reported by `setFen`. Only malformed text and positions that would break the engine's assumptions are
/// rejected, not every unreachable position.
pub const FenError = error{
    /// Malformed castling field (impossible rights are dropped silently instead).
    InvalidCastling,
    /// Malformed en passant field, or a square on the wrong rank for the side to move (an en passant square that is
    /// inconsistent with the pieces is dropped silently instead).
    InvalidEnPassant,
    /// A character in the piece placement that is neither a piece, a digit nor `/`.
    InvalidPiece,
    /// Wrong number of ranks or files.
    InvalidPlacement,
    InvalidSideToMove,
    /// Not a number, or above 150 (the 75-move rule ends the game before that).
    InvalidHalfmoveClock,
    InvalidFullmoveNumber,
    MissingKing,
    /// The side that is not to move is in check.
    OpponentInCheck,
    PawnOnBackRank,
    TooManyKings,
    /// The input ended before the field was complete.
    UnexpectedEnd,
};

/// Parses a FEN from the start of `input` and returns the unconsumed rest, e.g. " moves e2e4 e7e5". Fields must be
/// separated by exactly one space, and the halfmove clock and fullmove number are required.
///
/// Castling accepts `KQkq` (X-FEN: the outermost rook) and Shredder-FEN file letters. Rights that cannot be valid are
/// dropped. If `chess960` is false, this includes rights that don't use the standard king and rook squares.
///
/// An en passant square is only kept if a legal en passant capture exists, as `doMove` does it, so that equal
/// positions have equal Zobrist keys. Other en passant squares are dropped.
///
/// On error, `position` is left in an unspecified (partially filled) state.
pub fn setFen(
    position: *Position,
    state: *State,
    input: []const u8,
    chess960: bool,
) FenError![]const u8 {
    // Reads `setFen` input byte by byte. `index` is the offset of the next unread byte, so after an error it points one
    // past the offending byte.
    var cursor: struct {
        input: []const u8,
        index: usize = 0,

        fn next(cursor: *@This()) FenError!u8 {
            if (cursor.index >= cursor.input.len)
                return FenError.UnexpectedEnd;

            defer cursor.index += 1;

            return cursor.input[cursor.index];
        }
    } = .{ .input = input };

    state.* = .{
        .previous_state = null,
        .checkers = bitboard.empty,
        .blockers = .initFill(bitboard.empty),
        .threats = .initUndefined(),
        .all_threats = bitboard.empty,
        .castling_rights = .none,
        .captured_piece = null,
        .en_passant_square = null,
        .zobrist_key = 0,
        .halfmove_clock = undefined, // Set below.
        .repetition = 0,
    };

    position.* = .{
        .state = state,
        .board = .initFill(null),
        .type_occupancy = .initFill(bitboard.empty),
        .color_occupancy = .initFill(bitboard.empty),
        .castling_rights_mask = .initFill(.none),
        .castling_rook_square = @splat(undefined), // Only read for rights that are set.
        .castling_path = @splat(undefined), // Only read for rights that are set.
        .game_ply = undefined, // Set below.
        .plies_since_start = 0,
        .side_to_move = undefined, // Set below.
        .chess960 = chess960,
    };

    // 1. Piece placement, rank 8 down to rank 1. Piece keys are added to the Zobrist key here, `placePiece` does not.
    var ranks = std.mem.reverseIterator(std.enums.values(Rank));
    var rank = ranks.next().?;
    var file_count: usize = 0; // May reach 8, which `File` cannot represent.
    while (true) switch (try cursor.next()) {
        ' ' => break,
        '/' => {
            if (file_count != File.count)
                return FenError.InvalidPlacement;

            rank = ranks.next() orelse
                return FenError.InvalidPlacement;
            file_count = 0;
        },
        '1'...'8' => |char| {
            file_count += char - '0';

            if (file_count > File.count)
                return FenError.InvalidPlacement;
        },
        else => |char| {
            if (file_count >= File.count)
                return FenError.InvalidPlacement;

            const piece = Piece.fromChar(char) orelse
                return FenError.InvalidPiece;

            // Movegen assumes pawns never stand on a back rank.
            if (piece.type == .pawn and (rank == .@"1" or rank == .@"8"))
                return FenError.PawnOnBackRank;

            const square: Square = .fromCoords(@fromBackingInt(@intCast(file_count)), rank);

            position.placePiece(piece, square);
            state.zobrist_key ^= zobrist.pieceKey(piece, square);
            file_count += 1;
        },
    };

    if (rank != .@"1" or file_count != File.count)
        return FenError.InvalidPlacement;

    // Exactly one king per side, which makes `kingSquare` safe from here on.
    inline for (std.enums.values(Color)) |color| {
        switch (@popCount(position.pieceOccupancy(color, .king))) {
            0 => return FenError.MissingKing,
            1 => {},
            else => return FenError.TooManyKings,
        }
    }

    // 2. Side to move.
    position.side_to_move = switch (try cursor.next()) {
        'w' => .white,
        'b' => .black,
        else => return FenError.InvalidSideToMove,
    };

    if (position.side_to_move == .black)
        state.zobrist_key ^= zobrist.side_to_move_key;

    if (try cursor.next() != ' ')
        return FenError.InvalidSideToMove;

    // 3. Castling rights: `-`, or any of `KQkq` and file letters `A-Ha-h`.
    const castling_start = cursor.index;
    while (true) {
        const char = try cursor.next();

        if (char == ' ') {
            // Empty field (e.g. two consecutive spaces). No rights must be written as `-`.
            if (cursor.index == castling_start + 1)
                return FenError.InvalidCastling;
            break;
        }

        if (char == '-') {
            // Only valid as the entire field.
            if (cursor.index != castling_start + 1 or try cursor.next() != ' ')
                return FenError.InvalidCastling;
            break;
        }

        // Syntax errors are rejected, but rights that are merely impossible are skipped below.
        const lower = std.ascii.toLower(char);
        switch (lower) {
            'k', 'q', 'a'...'h' => {},
            else => return FenError.InvalidCastling,
        }

        const color: Color = if (std.ascii.isUpper(char)) .white else .black;
        const back_rank = Rank.@"1".relative(color);
        const king_square = position.kingSquare(color);

        // A king that can castle stands on files b-g of its back rank.
        if (king_square.rank() != back_rank or king_square.file() == .a or king_square.file() == .h)
            continue;

        // `between` excludes the king's square and includes the edge.
        const rooks = (switch (lower) {
            'k' => bitboard.between(king_square, Square.h1.relative(color)),
            'q' => bitboard.between(king_square, Square.a1.relative(color)),
            else => Square.fromCoords(File.fromChar(lower).?, back_rank).bitboard(),
        }) & position.pieceOccupancy(color, .rook);

        if (rooks == bitboard.empty)
            continue;

        // Outermost rook: highest square kingside, lowest queenside. A file letter leaves a single candidate.
        const rook_square: Square = if (lower == 'k') bitboard.msb(rooks) else bitboard.lsb(rooks);

        if (!chess960 and (king_square != Square.e1.relative(color) or
            rook_square != Square.relative(if (king_square.less(rook_square)) .h1 else .a1, color)))
            continue;

        // Duplicate rights (e.g. `KK`) are idempotent.
        position.addCastlingRight(color, rook_square);
    }

    // One key per combination of rights, so this must come after all rights are known.
    state.zobrist_key ^= zobrist.castleKey(state.castling_rights);

    // 4. En passant target square (the square behind a pawn that just double-pushed).
    const en_passant_char = try cursor.next();
    if (en_passant_char == '-') {
        if (try cursor.next() != ' ')
            return FenError.InvalidEnPassant;
    } else {
        const en_passant_file = File.fromChar(en_passant_char) orelse
            return FenError.InvalidEnPassant;

        // The double-pushed pawn belongs to the side that is not to move.
        const us = position.side_to_move;
        const expected_rank: Rank = if (us == .white) .@"6" else .@"3";
        if (Rank.fromChar(try cursor.next()) != expected_rank)
            return FenError.InvalidEnPassant;
        if (try cursor.next() != ' ')
            return FenError.InvalidEnPassant;

        const target: Square = .fromCoords(en_passant_file, expected_rank);
        const start: Square = .fromCoords(en_passant_file, if (us == .white) .@"7" else .@"2"); // Where the pawn came from.
        const pushed: Square = .fromCoords(en_passant_file, if (us == .white) .@"5" else .@"4"); // Where it stands now.

        // Inconsistent setups are ignored rather than rejected, so doMove/undoMove never capture a missing pawn.
        // Likewise the square is dropped if no legal capture exists, so equal positions get equal Zobrist keys. This
        // is the same rule `doMove` uses when it sets the square.
        if (position.onSquare(target) == null and
            position.onSquare(start) == null and
            position.onSquare(pushed) == Piece.create(us.opposite(), .pawn) and
            position.enPassantCapturePossible(us, target))
        {
            state.en_passant_square = target;
            state.zobrist_key ^= zobrist.enPassantKey(en_passant_file);
        }
    }

    // 5. Halfmove clock. The 50-move rule allows a draw claim at 100 plies after which we don't support the position.
    const halfmove_end = std.mem.indexOfScalarPos(u8, input, cursor.index, ' ') orelse
        return FenError.UnexpectedEnd;
    const halfmove = std.fmt.parseUnsigned(u32, input[cursor.index..halfmove_end], 10) catch
        return FenError.InvalidHalfmoveClock;
    if (halfmove > 100)
        return FenError.InvalidHalfmoveClock;

    state.halfmove_clock = halfmove;
    cursor.index = halfmove_end + 1;

    // 6. Fullmove number, ending at the next space or the end of input. Zero is tolerated and treated as one.
    const fullmove_end = std.mem.indexOfScalarPos(u8, input, cursor.index, ' ') orelse input.len;
    const fullmove = std.fmt.parseUnsigned(u32, input[cursor.index..fullmove_end], 10) catch
        return FenError.InvalidFullmoveNumber;

    position.game_ply = 2 * (@as(usize, @max(fullmove, 1)) - 1) + @intFromBool(position.side_to_move == .black);

    state.checkers = position.computeCheckers(position.side_to_move);

    if (position.computeCheckers(position.side_to_move.opposite()) != bitboard.empty)
        return FenError.OpponentInCheck;

    state.blockers.set(.white, position.computeBlockers(.white));
    state.blockers.set(.black, position.computeBlockers(.black));

    return input[fullmove_end..];
}

/// Sets `position` to the standard starting position.
pub fn setStartPosition(position: *Position, state: *State) void {
    _ = setFen(position, state, start_fen, false) catch unreachable;
}

/// Sets `position` to the Kiwipete test position.
pub fn setKiwipetePosition(position: *Position, state: *State) void {
    _ = setFen(position, state, kiwipete_fen, false) catch unreachable;
}

/// Writes `position` as FEN. Castling rights are written as `KQkq`, or as Shredder-FEN file letters if
/// `position.chess960` is set.
pub fn writeFen(position: *const Position, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    // 1. Piece placement, rank 8 down to rank 1.
    var ranks = std.mem.reverseIterator(std.enums.values(Rank));
    while (ranks.next()) |rank| {
        if (rank != .@"8")
            try writer.writeByte('/');

        // Consecutive empty squares are written as a single digit, flushed when a piece or the end of the rank follows.
        var empty_count: u8 = 0;
        for (std.enums.values(File)) |file| {
            const piece = position.onSquare(.fromCoords(file, rank)) orelse {
                empty_count += 1;
                continue;
            };

            if (empty_count > 0) {
                try writer.writeByte('0' + empty_count);
                empty_count = 0;
            }
            try writer.writeByte(piece.toChar());
        }

        if (empty_count > 0)
            try writer.writeByte('0' + empty_count);
    }

    // 2. Side to move.
    try writer.writeAll(if (position.side_to_move == .white) " w " else " b ");

    // 3. Castling rights, in the order KQkq.
    const rights = position.state.castling_rights;
    if (rights == Castling.none) {
        try writer.writeByte('-');
    } else {
        for (std.enums.values(Color)) |color| {
            for ([_]bool{ true, false }) |kingside| {
                const right: Castling = .right(color, kingside);

                if (!rights.hasAny(right))
                    continue;

                // Shredder-FEN names the rook's file, which is the lowercase tag name of the `File`.
                const char: u8 = if (position.chess960)
                    @tagName(position.castlingRookSquare(right).file())[0]
                else if (kingside) 'k' else 'q';

                try writer.writeByte(if (color == .white) std.ascii.toUpper(char) else char);
            }
        }
    }
    try writer.writeByte(' ');

    // 4. En passant square.
    if (position.state.en_passant_square) |square| {
        try writer.print("{s}{s}", .{ @tagName(square.file()), @tagName(square.rank()) });
    } else {
        try writer.writeByte('-');
    }

    // 5/6. Halfmove clock and fullmove number.
    try writer.print(" {d} {d}", .{ position.state.halfmove_clock, position.game_ply / 2 + 1 });
}

/// Prints a board diagram, the FEN and the Zobrist key.
pub fn format(position: *const Position, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const separator = "+---+---+---+---+---+---+---+---+\n";

    try writer.writeAll(separator);

    var ranks = std.mem.reverseIterator(std.enums.values(Rank));
    while (ranks.next()) |rank| {
        for (std.enums.values(File)) |file| {
            const piece = position.onSquare(.fromCoords(file, rank));
            try writer.print("| {c} ", .{if (piece) |p| p.toChar() else ' '});
        }

        try writer.print("| {s}\n" ++ separator, .{@tagName(rank)});
    }

    try writer.writeAll("  a   b   c   d   e   f   g   h\nFEN: ");
    try position.writeFen(writer);
    try writer.print("\nZobrist Hash: 0x{x:0>16}", .{position.state.zobrist_key});
}
