//! Fixed-depth searches over a fixed position set. The node total is the bench signature: it changes only when search
//! behaviour changes, so a pure speedup must leave it untouched.
const std = @import("std");
const pollock = @import("pollock");
const search = pollock.search;

pub const default_depth = 10;

/// Positions from the archived gauntlet games, spread from the end of the book to the endgame.
const positions = [_][]const u8{
    "r3kb1r/ppp1qppp/2n3n1/4Pb2/2Pp4/P4NBP/1P1NPPP1/R2QKB1R w KQkq - 1 10",
    "r3k1nr/1p3p1p/1pn1B1p1/8/8/2P1P2P/P4P2/R1B1K1NR b KQkq - 0 14",
    "3r1rk1/1p3ppp/pqn2n2/2R5/2B5/P4N1P/1PQ2PP1/R5K1 b - - 2 21",
    "r7/2q2nk1/p2b1nB1/1p1p4/3Pp1bN/2P3P1/5PKP/R1Q2R2 w - - 6 28",
    "8/2rnrnk1/1p2p1p1/2p4p/2P1NP1P/3RPBP1/8/3R2K1 w - - 2 38",
    "8/8/3R4/p3p1kb/P1p1P3/r2P4/2K5/7R w - - 0 53",
    "rn2kb1r/pp2pppp/2p2n2/5b2/8/2P2N2/PP1PBPPP/RNB1R1K1 b kq - 0 8",
    "r2q1rk1/pbp2pbp/1p4p1/3nBn2/2BP4/5N2/PP1NQPPP/R3R1K1 w - - 0 16",
    "4r1k1/2p1np1p/2nq2pb/1p1p1b2/1P1P4/2PN2P1/1B3PBP/r2QRNK1 w - - 0 21",
    "3r4/pp2ppkp/5n2/2Pr2pq/PP6/4PN1P/1R4P1/2Q1R1K1 b - - 0 29",
    "5r2/p2kb1QP/bpp1p3/8/8/2B2B2/5KP1/2q5 b - - 4 39",
    "8/8/7p/1r6/5k2/8/4K3/8 b - - 3 52",
    "rnbqkb1r/pp3ppp/2p5/3p4/2PPn3/4PN2/PP4PP/RNBQ1BKR w kq - 0 8",
    "r3k2r/1bqp1pp1/p2bp1n1/4n2p/2p1P3/P1N1B2P/BPPNQPP1/R4RK1 b kq - 0 15",
    "r4rk1/p3bppp/2p1pn2/2p1R2P/3q1B2/2NP1RQ1/PPP3PK/8 b - - 3 21",
    "1r6/4kp2/r1p2np1/1p5p/p1RRN3/P3P2P/1P3PP1/5K2 w - - 0 29",
    "4nb2/5pk1/6pp/4P3/4NP2/4R1PP/1N5K/r7 w - - 0 39",
    "8/8/2k3K1/p5P1/8/2N4n/8/8 b - - 0 51",
    "r1bq1rk1/1p2bppp/p1n1pn2/2pP4/8/3P1NP1/PPPN1PBP/R1BQR1K1 b - - 0 9",
    "r4rk1/4ppbp/p3b1p1/npp5/4PB2/1PP2N2/P3BPPP/2RR2K1 w - - 0 16",
    "r2q2k1/pp5p/n1p3p1/5b2/2P1r3/1P1p1NP1/P2Q1PBP/R4RK1 w - - 0 22",
    "3r1k2/3qp1bp/1p3ppN/p2n4/P2P4/7P/1PrB1PP1/R2QR1K1 b - - 3 28",
    "5Nk1/p7/1p1Q2pq/5p2/2P2R1P/1P6/5PK1/4r3 b - - 0 40",
    "3b2k1/1pq2p2/p2p4/P2P1PPp/1Q6/2PB1KP1/8/8 b - - 0 50",
    "rnbq1rk1/pp2ppbp/5np1/2p5/4p3/3P2PP/PPPNNPB1/R1BQK2R w KQ - 0 8",
    "r1b2rk1/4p1bp/1np2pp1/1p1p4/2pP1B2/P1P1PN1P/1PB1KPP1/R6R b - - 1 16",
    "r1bb2k1/1p3p1p/pQnNp1p1/8/6n1/P4NB1/1P2BPPP/R5K1 b - - 0 21",
    "r4rk1/1R3p2/4p2p/2pnP1p1/1p6/1P4P1/2P2P1P/R1B3K1 w - - 2 30",
    "k6r/1p3pr1/p7/P3p1P1/1Pn1BBP1/6Rp/2K1R2P/b7 w - - 0 39",
    "8/5k1p/3K2p1/8/3B1PP1/7P/6b1/8 w - - 1 51",
    "rnb1k1nr/ppp2ppp/8/3q4/3P4/5QP1/PPP3KP/RNB2B1R b kq - 1 9",
    "4kb1r/1p4pp/r1p1bn2/p1Pp1p2/3Pp3/1P2N1P1/nP1BPPBP/R4RK1 w k - 0 16",
    "3r1r2/pkpp2p1/1p2p2p/qP1nP3/8/5N2/P3QPPP/R1R3K1 w - - 0 21",
    "1r2r1k1/5p1p/3b1qp1/p1B5/P1P2PP1/1p1N4/6QP/3RR1K1 b - - 0 29",
    "8/p4pb1/2B3pk/K2N1b1p/PP3P2/4R1P1/7P/r7 b - - 0 39",
    "7r/3k4/p2P4/Pp3p2/1Pp1qP2/4P2r/4QKR1/6R1 b - - 2 51",
    "rn1qkb1r/pp3ppp/1n2p3/2ppP3/5Pb1/N2P1N2/PPPB2PP/R2QKB1R w KQkq - 0 8",
    "2kr3r/pp1bp2p/2n2n1b/2p5/2N1PNp1/2P3P1/PPK3BP/R1B2R2 b - - 3 15",
    "5rk1/2qb3p/4pp2/bppp4/5PQ1/1P1P4/1BPN2PP/5RK1 b - - 5 22",
    "8/pp3kpp/1p6/nP1R2P1/2rN4/8/PKP3P1/8 w - - 7 28",
    "7R/5rp1/3n3p/2N1kp2/1P2p1P1/4P2P/5PK1/8 w - - 0 38",
    "6r1/R7/8/1k3p1p/1p3P1P/2p5/2P2P2/3K4 w - - 5 53",
    "r1bqk2r/ppp3pp/2np1n2/4pp2/2P5/P1BP1N2/1PQ1PPPP/R3KB1R b KQkq - 0 8",
    "1r3rk1/2q2ppp/Q2bpn2/2p5/N2n1P2/3B3P/PPP3P1/R1B2R1K w - - 2 16",
    "r2q1rk1/1ppb3p/2n3p1/p2N4/2P1P1n1/1P3NQ1/PB4PP/R4q1K w - - 0 22",
    "4r2k/6bp/6p1/1N2n2n/1PpN4/5P2/1PB3PP/r1B2R1K b - - 0 29",
    "2r5/p2n4/3Pk1p1/N1P2p1p/1P3B1P/P1K2b2/3R4/8 b - - 0 40",
    "8/8/5k2/6p1/1p1NKp2/1P2p3/7r/3B4 b - - 6 50",
};

pub const Total = struct {
    nodes: u64 = 0,
    elapsed: i64 = 0,
};

/// Searches every position from a cleared engine, so each result is independent of the others.
pub fn run(io: std.Io, table: []search.Entry, net: ?*const pollock.wide_nnue.Network, depth: u8) !Total {
    var engine = search.Engine{ .io = io, .table = table };
    var total: Total = .{};
    for (positions) |fen| {
        var position: p.Position = undefined;
        var state: p.Position.State = undefined;
        _ = try p.uci_position.readFen(&position, &state, fen);
        engine.reset();
        const result = engine.run(&position, net, &.{}, .{ .depth = depth });
        total.nodes += result.nodes;
        total.elapsed += result.elapsed;
    }
    return total;
}
