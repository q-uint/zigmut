const std = @import("std");

fn clamp(x: i32, lo: i32, hi: i32) i32 {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn abs(x: i32) i32 {
    if (x < 0) return -x;
    return x;
}

fn minMax(a: i32, b: i32) struct { min: i32, max: i32 } {
    if (a <= b) return .{ .min = a, .max = b };
    return .{ .min = b, .max = a };
}

fn lerp(a: i32, b: i32, t_num: i32, t_den: i32) i32 {
    return a + @divTrunc((b - a) * t_num, t_den);
}

fn sumRange(lo: i32, hi: i32) i32 {
    var total: i32 = 0;
    var i: i32 = lo;
    while (i <= hi) : (i += 1) {
        total += i;
    }
    return total;
}

fn dotProduct(ax: i32, ay: i32, bx: i32, by: i32) i32 {
    return ax * bx + ay * by;
}

fn manhattan(x1: i32, y1: i32, x2: i32, y2: i32) i32 {
    return abs(x2 - x1) + abs(y2 - y1);
}

fn inBounds(x: i32, y: i32, w: i32, h: i32) bool {
    return x >= 0 and y >= 0 and x < w and y < h;
}

fn classify(x: i32) i32 {
    if (x < -10) return -2;
    if (x < 0) return -1;
    if (x == 0) return 0;
    if (x <= 10) return 1;
    return 2;
}

fn powerOfTwo(n: u32) bool {
    return n > 0 and (n & (n - 1)) == 0;
}

fn gcd(a_in: u32, b_in: u32) u32 {
    var a = a_in;
    var b = b_in;
    while (b != 0) {
        const t = b;
        b = a % b;
        a = t;
    }
    return a;
}

fn bitwiseSwap(a: i32, b: i32) struct { a: i32, b: i32 } {
    const x = a ^ b;
    return .{ .a = x ^ a, .b = x ^ b };
}

fn saturatingAdd(a: i32, b: i32) i32 {
    const max_val: i32 = std.math.maxInt(i32);
    const min_val: i32 = std.math.minInt(i32);
    if (b > 0 and a > max_val - b) return max_val;
    if (b < 0 and a < min_val - b) return min_val;
    return a + b;
}

fn midpoint(a: i32, b: i32) i32 {
    return a + @divTrunc(b - a, 2);
}

test "clamp" {
    try std.testing.expectEqual(@as(i32, 0), clamp(-5, 0, 10));
    try std.testing.expectEqual(@as(i32, 10), clamp(15, 0, 10));
    try std.testing.expectEqual(@as(i32, 5), clamp(5, 0, 10));
}

test "abs" {
    try std.testing.expectEqual(@as(i32, 5), abs(-5));
    try std.testing.expectEqual(@as(i32, 5), abs(5));
    try std.testing.expectEqual(@as(i32, 0), abs(0));
}

test "minMax" {
    const r1 = minMax(3, 7);
    try std.testing.expectEqual(@as(i32, 3), r1.min);
    try std.testing.expectEqual(@as(i32, 7), r1.max);
    const r2 = minMax(7, 3);
    try std.testing.expectEqual(@as(i32, 3), r2.min);
    try std.testing.expectEqual(@as(i32, 7), r2.max);
}

test "lerp" {
    try std.testing.expectEqual(@as(i32, 5), lerp(0, 10, 1, 2));
    try std.testing.expectEqual(@as(i32, 0), lerp(0, 10, 0, 1));
}

test "sumRange" {
    try std.testing.expectEqual(@as(i32, 15), sumRange(1, 5));
    try std.testing.expectEqual(@as(i32, 0), sumRange(0, 0));
}

test "dotProduct" {
    try std.testing.expectEqual(@as(i32, 11), dotProduct(1, 2, 3, 4));
    try std.testing.expectEqual(@as(i32, 0), dotProduct(1, 0, 0, 1));
}

test "manhattan" {
    try std.testing.expectEqual(@as(i32, 4), manhattan(0, 0, 2, 2));
    try std.testing.expectEqual(@as(i32, 0), manhattan(5, 5, 5, 5));
}

test "inBounds" {
    try std.testing.expect(inBounds(5, 5, 10, 10));
    try std.testing.expect(!inBounds(-1, 5, 10, 10));
    try std.testing.expect(!inBounds(5, 10, 10, 10));
}

test "classify" {
    try std.testing.expectEqual(@as(i32, -2), classify(-20));
    try std.testing.expectEqual(@as(i32, -1), classify(-5));
    try std.testing.expectEqual(@as(i32, 0), classify(0));
    try std.testing.expectEqual(@as(i32, 1), classify(5));
    try std.testing.expectEqual(@as(i32, 2), classify(20));
}

test "powerOfTwo" {
    try std.testing.expect(powerOfTwo(1));
    try std.testing.expect(powerOfTwo(16));
    try std.testing.expect(!powerOfTwo(0));
    try std.testing.expect(!powerOfTwo(6));
}

test "gcd" {
    try std.testing.expectEqual(@as(u32, 6), gcd(12, 18));
    try std.testing.expectEqual(@as(u32, 1), gcd(7, 13));
}

test "bitwiseSwap" {
    const r = bitwiseSwap(3, 5);
    try std.testing.expectEqual(@as(i32, 5), r.a);
    try std.testing.expectEqual(@as(i32, 3), r.b);
}

test "saturatingAdd" {
    try std.testing.expectEqual(@as(i32, 5), saturatingAdd(2, 3));
    try std.testing.expectEqual(std.math.maxInt(i32), saturatingAdd(std.math.maxInt(i32), 1));
    try std.testing.expectEqual(std.math.minInt(i32), saturatingAdd(std.math.minInt(i32), -1));
}

test "midpoint" {
    try std.testing.expectEqual(@as(i32, 5), midpoint(0, 10));
    try std.testing.expectEqual(@as(i32, 3), midpoint(3, 3));
}
