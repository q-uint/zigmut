const std = @import("std");
const testing = std.testing;
const ast_walker = @import("ast_walker.zig");
const codegen = @import("codegen.zig");
const mutator = @import("mutator.zig");

fn parse(gpa: std.mem.Allocator, src: []const u8) !std.zig.Ast {
    const duped = try gpa.dupeZ(u8, src);
    return std.zig.Ast.parse(gpa, duped, .zig);
}

fn freeParsed(gpa: std.mem.Allocator, tree: *std.zig.Ast) void {
    gpa.free(tree.source);
    tree.deinit(gpa);
}

test "collect arithmetic mutations" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) u32 { return a + b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    try testing.expectEqual(@as(usize, 1), sites.len);
    try testing.expectEqual(ast_walker.NodeTag.add, sites[0].original_tag);
    try testing.expectEqual(@as(usize, 3), sites[0].replacements.len);
}

test "collect comparison mutations" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) bool { return a < b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    try testing.expectEqual(@as(usize, 1), sites.len);
    try testing.expectEqual(ast_walker.NodeTag.less_than, sites[0].original_tag);
    // less_than -> greater_than, less_or_equal
    try testing.expectEqual(@as(usize, 2), sites[0].replacements.len);
}

test "collect boolean mutations" {
    const gpa = testing.allocator;
    const src = "fn f(a: bool, b: bool) bool { return a and b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    try testing.expectEqual(@as(usize, 1), sites.len);
    try testing.expectEqual(ast_walker.NodeTag.bool_and, sites[0].original_tag);
    try testing.expectEqual(@as(usize, 1), sites[0].replacements.len);
    try testing.expectEqual(ast_walker.NodeTag.bool_or, sites[0].replacements[0]);
}

test "collect assignment mutations" {
    const gpa = testing.allocator;
    const src = "fn f(a: *u32) void { a.* += 1; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    try testing.expectEqual(@as(usize, 1), sites.len);
    try testing.expectEqual(ast_walker.NodeTag.assign_add, sites[0].original_tag);
}

test "no mutations for non-mutable ops" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32) u32 { return a; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    try testing.expectEqual(@as(usize, 0), sites.len);
}

test "multiple mutation sites" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) u32 { return a + b - a; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    try testing.expectEqual(@as(usize, 2), sites.len);
}

test "mutator replaces operator" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) u32 { return a + b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    // Replace + with -
    const result = try mutator.applyMutation(gpa, tree, sites[0], .sub);
    defer gpa.free(result);

    try testing.expect(std.mem.indexOf(u8, result, "a - b") != null);
    try testing.expect(std.mem.indexOf(u8, result, "a + b") == null);
}

test "mutator replaces comparison" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) bool { return a < b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    const result = try mutator.applyMutation(gpa, tree, sites[0], .greater_than);
    defer gpa.free(result);

    try testing.expect(std.mem.indexOf(u8, result, "a > b") != null);
}

test "codegen produces preamble" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) u32 { return a + b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    try testing.expect(std.mem.indexOf(u8, result.source, "__zmut_id") != null);
    try testing.expect(std.mem.indexOf(u8, result.source, "ZIGMUT_ID") != null);
}

test "codegen mutant count matches replacements" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) u32 { return a + b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    // add has 3 replacements: sub, mul, div
    try testing.expectEqual(@as(u32, 3), result.mutant_count);
}

test "codegen embeds if-else chain for expressions" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) u32 { return a + b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    // Should contain runtime switch for mutant 1 (sub)
    try testing.expect(std.mem.indexOf(u8, result.source, "if (__zmut_id() == 1)") != null);
    try testing.expect(std.mem.indexOf(u8, result.source, "a - b") != null);
    // Should contain the original op as the else fallback
    try testing.expect(std.mem.indexOf(u8, result.source, "a + b)") != null);
}

test "codegen handles multiple sites" {
    const gpa = testing.allocator;
    // a + b has 3 replacements, a < b has 2 replacements = 5 total
    const src =
        \\fn f(a: u32, b: u32) u32 {
        \\    if (a < b) return a + b;
        \\    return 0;
        \\}
    ;
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    try testing.expectEqual(@as(u32, 5), result.mutant_count);
    try testing.expectEqual(@as(usize, 0), result.skipped_ids.len);
}

test "codegen no skipped ids for expression ops" {
    const gpa = testing.allocator;
    const src = "fn f(a: u32, b: u32) u32 { return a + b; }";
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    try testing.expectEqual(@as(usize, 0), result.skipped_ids.len);
}

test "codegen handles assignment with semicolon" {
    const gpa = testing.allocator;
    const src =
        \\fn f() void {
        \\    var x: u32 = 0;
        \\    x += 1;
        \\    _ = x;
        \\}
    ;
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    try testing.expectEqual(@as(usize, 1), sites.len);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    // Assignment with trailing ';' should not be skipped.
    try testing.expectEqual(@as(usize, 0), result.skipped_ids.len);
    // Should produce block-style if-else.
    try testing.expect(std.mem.indexOf(u8, result.source, "if (__zmut_id() == 1) {") != null);
}

test "codegen handles nested expressions" {
    const gpa = testing.allocator;
    const src =
        \\fn f(a: u32, b: u32, c: u32) u32 {
        \\    return a + b * c;
        \\}
    ;
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    // Should find both + and * as mutation sites.
    try testing.expectEqual(@as(usize, 2), sites.len);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    // Verify the generated source is valid Zig by parsing it.
    const gen_src = try gpa.dupeZ(u8, result.source);
    defer gpa.free(gen_src);
    var gen_tree = try std.zig.Ast.parse(gpa, gen_src, .zig);
    defer gen_tree.deinit(gpa);

    try testing.expectEqual(@as(usize, 0), gen_tree.errors.len);
}

test "codegen handles deeply nested expressions" {
    const gpa = testing.allocator;
    // Three levels: (a + b) is inside (a + b) * c, which is inside ... - d
    const src =
        \\fn f(a: u32, b: u32, c: u32, d: u32) u32 {
        \\    return (a + b) * c - d;
        \\}
    ;
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    try testing.expectEqual(@as(usize, 3), sites.len);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    const gen_src = try gpa.dupeZ(u8, result.source);
    defer gpa.free(gen_src);
    var gen_tree = try std.zig.Ast.parse(gpa, gen_src, .zig);
    defer gen_tree.deinit(gpa);

    try testing.expectEqual(@as(usize, 0), gen_tree.errors.len);
}

test "codegen output compiles for unsigned arithmetic" {
    const gpa = testing.allocator;
    const src =
        \\fn add(a: u32, b: u32) u32 {
        \\    return a + b;
        \\}
        \\test "add" {
        \\    try @import("std").testing.expectEqual(@as(u32, 3), add(1, 2));
        \\}
    ;
    var tree = try parse(gpa, src);
    defer freeParsed(gpa, &tree);

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    const result = try codegen.generate(gpa, tree, sites);
    defer gpa.free(result.source);
    defer gpa.free(result.skipped_ids);

    // Verify the generated source is valid Zig by parsing it.
    const gen_src = try gpa.dupeZ(u8, result.source);
    defer gpa.free(gen_src);
    var gen_tree = try std.zig.Ast.parse(gpa, gen_src, .zig);
    defer gen_tree.deinit(gpa);

    try testing.expectEqual(@as(usize, 0), gen_tree.errors.len);
}
