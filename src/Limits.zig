const std = @import("std");

pub const Limits = struct {
    depth: usize = 128,
    nodes: u64 = std.math.maxInt(u64),
    // budget: ?Budget = null,
    wait_for_stop: bool = false,
};
