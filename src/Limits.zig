const std = @import("std");

const Limits = @This();

wtime: ?u64 = null,
btime: ?u64 = null,
winc: ?u64 = null,
binc: ?u64 = null,
movestogo: ?u32 = null,
movetime: ?u64 = null,
depth: ?u32 = null,
nodes: ?u64 = null,
mate: ?u32 = null,
infinite: bool = false,
ponder: bool = false,
// searchmoves: filter for root moves, parsed once the root is known.

/// Worker 0 must not return until `stop` / `ponderhit`.
pub fn waitsForStop(limits: *const Limits) bool {
    return limits.infinite or limits.ponder;
}
