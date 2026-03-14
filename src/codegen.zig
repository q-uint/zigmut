const std = @import("std");
const Ast = std.zig.Ast;
const ast_walker = @import("ast_walker.zig");
const MutationSite = ast_walker.MutationSite;
const NodeTag = ast_walker.NodeTag;

const preamble =
    \\const __zmut_std = @import("std");
    \\var __zmut_cached: ?usize = null;
    \\fn __zmut_id() usize {
    \\    if (__zmut_cached) |id| return id;
    \\    const env = __zmut_std.posix.getenv("ZIGMUT_ID");
    \\    if (env) |e| {
    \\        __zmut_cached = __zmut_std.fmt.parseInt(usize, e, 10) catch 0;
    \\    } else {
    \\        __zmut_cached = 0;
    \\    }
    \\    return __zmut_cached.?;
    \\}
    \\
;

pub const CombinedResult = struct {
    source: []u8,
    mutant_count: u32,
    skipped_ids: []u32,
};

const Adjustment = struct {
    original_start: u32,
    original_end: u32,
    delta: i64,
};

fn adjustPos(pos: u32, adjustments: []const Adjustment) u32 {
    var result: i64 = @intCast(pos);
    for (adjustments) |adj| {
        if (pos >= adj.original_end) {
            result += adj.delta;
        }
    }
    return @intCast(result);
}

fn isBuiltinOp(tag: NodeTag) bool {
    return tag == .div or tag == .mod;
}

fn writeExpr(
    w: std.ArrayList(u8).Writer,
    tag: NodeTag,
    lhs: []const u8,
    rhs: []const u8,
) !void {
    switch (tag) {
        .div => try w.print("@divTrunc({s}, {s})", .{ lhs, rhs }),
        .mod => try w.print("@mod({s}, {s})", .{ lhs, rhs }),
        else => try w.print("{s} {s} {s}", .{ lhs, nodeTagToLexeme(tag), rhs }),
    }
}

fn nodeTagToLexeme(tag: NodeTag) []const u8 {
    const tok_tag: std.zig.Token.Tag = switch (tag) {
        .add => .plus,
        .sub => .minus,
        .mul => .asterisk,
        .add_wrap => .plus_percent,
        .sub_wrap => .minus_percent,
        .mul_wrap => .asterisk_percent,
        .add_sat => .plus_pipe,
        .sub_sat => .minus_pipe,
        .mul_sat => .asterisk_pipe,
        .equal_equal => .equal_equal,
        .bang_equal => .bang_equal,
        .less_than => .angle_bracket_left,
        .greater_than => .angle_bracket_right,
        .less_or_equal => .angle_bracket_left_equal,
        .greater_or_equal => .angle_bracket_right_equal,
        .bool_and => .keyword_and,
        .bool_or => .keyword_or,
        .bit_and => .ampersand,
        .bit_or => .pipe,
        .bit_xor => .caret,
        .shl => .angle_bracket_angle_bracket_left,
        .shr => .angle_bracket_angle_bracket_right,
        .assign_add => .plus_equal,
        .assign_sub => .minus_equal,
        .assign_mul => .asterisk_equal,
        .assign_div => .slash_equal,
        else => unreachable,
    };
    return tok_tag.lexeme().?;
}

fn isAssignment(tag: NodeTag) bool {
    return switch (tag) {
        .assign_add, .assign_sub, .assign_mul, .assign_div => true,
        else => false,
    };
}

const SpannedSite = struct {
    site: MutationSite,
    first_mutant_id: u32,
    span_start: u32,
    span_end: u32,
    lhs_start: u32,
    lhs_end: u32,
    rhs_start: u32,
    rhs_end: u32,
    skip: bool,
};

pub fn generate(
    gpa: std.mem.Allocator,
    tree: Ast,
    sites: []const MutationSite,
) !CombinedResult {
    // Render to normalized source.
    const rendered = try tree.renderAlloc(gpa);
    defer gpa.free(rendered);

    // Re-parse for accurate token positions.
    const sentinel = try gpa.dupeZ(u8, rendered);
    defer gpa.free(sentinel);
    var rtree = try Ast.parse(gpa, sentinel, .zig);
    defer rtree.deinit(gpa);

    // Compute spans for each site using the re-parsed tree.
    var spanned: std.ArrayList(SpannedSite) = .empty;
    defer spanned.deinit(gpa);

    var next_mutant_id: u32 = 1;
    for (sites) |site| {
        const node: Ast.Node.Index = @enumFromInt(site.node_idx);
        const lhs, const rhs = rtree.nodeData(node).node_and_node;
        const expr_first = rtree.firstToken(node);
        const expr_last = rtree.lastToken(node);
        const lhs_first = rtree.firstToken(lhs);
        const lhs_last = rtree.lastToken(lhs);
        const rhs_first = rtree.firstToken(rhs);
        const rhs_last = rtree.lastToken(rhs);

        var span_end = tokenEnd(rtree, expr_last);
        var skip = false;

        if (isAssignment(site.original_tag)) {
            // Check if followed by ';' -- if so, include it in the span.
            const next_tok = expr_last + 1;
            if (rtree.tokenTag(next_tok) == .semicolon) {
                span_end = tokenEnd(rtree, next_tok);
            } else {
                // Assignment in expression context (e.g. while continue),
                // can't wrap in block statement -- skip.
                skip = true;
            }
        }

        try spanned.append(gpa, .{
            .site = site,
            .first_mutant_id = next_mutant_id,
            .span_start = rtree.tokenStart(expr_first),
            .span_end = span_end,
            .lhs_start = rtree.tokenStart(lhs_first),
            .lhs_end = tokenEnd(rtree, lhs_last),
            .rhs_start = rtree.tokenStart(rhs_first),
            .rhs_end = tokenEnd(rtree, rhs_last),
            .skip = skip,
        });
        next_mutant_id += @intCast(site.replacements.len);
    }
    const total_mutants = next_mutant_id - 1;

    // Collect skipped mutant IDs.
    var skipped: std.ArrayList(u32) = .empty;
    for (spanned.items) |ss| {
        if (!ss.skip) continue;
        var id = ss.first_mutant_id;
        for (0..ss.site.replacements.len) |_| {
            try skipped.append(gpa, id);
            id += 1;
        }
    }

    // Sort by span size ascending (innermost first).
    std.mem.sort(SpannedSite, spanned.items, {}, struct {
        fn lessThan(_: void, a: SpannedSite, b: SpannedSite) bool {
            const a_size = a.span_end - a.span_start;
            const b_size = b.span_end - b.span_start;
            if (a_size != b_size) return a_size < b_size;
            return a.span_start > b.span_start;
        }
    }.lessThan);

    // Build the source, processing innermost sites first.
    var source: std.ArrayList(u8) = .empty;
    try source.appendSlice(gpa, rendered);

    var adjustments: std.ArrayList(Adjustment) = .empty;
    defer adjustments.deinit(gpa);

    for (spanned.items) |ss| {
        if (ss.skip) continue;

        const adj_start = adjustPos(ss.span_start, adjustments.items);
        const adj_end = adjustPos(ss.span_end, adjustments.items);
        const adj_lhs_start = adjustPos(ss.lhs_start, adjustments.items);
        const adj_lhs_end = adjustPos(ss.lhs_end, adjustments.items);
        const adj_rhs_start = adjustPos(ss.rhs_start, adjustments.items);
        const adj_rhs_end = adjustPos(ss.rhs_end, adjustments.items);

        const lhs_text = source.items[adj_lhs_start..adj_lhs_end];
        const rhs_text = source.items[adj_rhs_start..adj_rhs_end];

        // Build replacement text.
        var repl: std.ArrayList(u8) = .empty;
        defer repl.deinit(gpa);
        const w = repl.writer(gpa);

        var mid = ss.first_mutant_id;
        if (isAssignment(ss.site.original_tag)) {
            for (ss.site.replacements) |replacement| {
                try w.print("if (__zmut_id() == {d}) {{ ", .{mid});
                try writeExpr(w, replacement, lhs_text, rhs_text);
                try w.print("; }} else ", .{});
                mid += 1;
            }
            try w.print("{{ ", .{});
            try writeExpr(w, ss.site.original_tag, lhs_text, rhs_text);
            try w.print("; }}", .{});
        } else {
            try repl.append(gpa, '(');
            for (ss.site.replacements) |replacement| {
                try w.print("if (__zmut_id() == {d}) ", .{mid});
                try writeExpr(w, replacement, lhs_text, rhs_text);
                try w.print(" else ", .{});
                mid += 1;
            }
            try writeExpr(w, ss.site.original_tag, lhs_text, rhs_text);
            try repl.append(gpa, ')');
        }

        const old_len = adj_end - adj_start;
        const new_len: u32 = @intCast(repl.items.len);
        const delta: i64 = @as(i64, new_len) - @as(i64, old_len);

        try source.replaceRange(gpa, adj_start, old_len, repl.items);

        try adjustments.append(gpa, .{
            .original_start = ss.span_start,
            .original_end = ss.span_end,
            .delta = delta,
        });
    }

    // Prepend preamble.
    try source.insertSlice(gpa, 0, preamble);

    return .{
        .source = try source.toOwnedSlice(gpa),
        .mutant_count = total_mutants,
        .skipped_ids = try skipped.toOwnedSlice(gpa),
    };
}

fn tokenEnd(tree: Ast, token: Ast.TokenIndex) u32 {
    const start = tree.tokenStart(token);
    const slice = tree.tokenSlice(token);
    return start + @as(u32, @intCast(slice.len));
}
