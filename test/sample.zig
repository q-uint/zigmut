const std = @import("std");

fn clamp(x: i32, lo: i32, hi: i32) i32 {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

test "clamp low" {
    try std.testing.expectEqual(@as(i32, 0), clamp(-5, 0, 10));
}

// Missing test for upper bound -- x > hi mutation will survive.
