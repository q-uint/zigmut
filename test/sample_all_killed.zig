const std = @import("std");

fn score(x: u32) u32 {
    if (x == 0) return 0;
    return x * 2 + 1;
}

test "zero returns zero" {
    // Kills: == -> !=
    try std.testing.expectEqual(@as(u32, 0), score(0));
}

test "non-zero computes correctly" {
    // Kills: * -> +, -, /  and  + -> -, *, /
    try std.testing.expectEqual(@as(u32, 7), score(3));
}
