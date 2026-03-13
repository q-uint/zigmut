const std = @import("std");
const ast_walker = @import("ast_walker.zig");
const MutationSite = ast_walker.MutationSite;
const NodeTag = ast_walker.NodeTag;
const TokenTag = std.zig.Token.Tag;

fn nodeTagToTokenTag(node_tag: NodeTag) TokenTag {
    return switch (node_tag) {
        .add => .plus,
        .sub => .minus,
        .mul => .asterisk,
        .div => .slash,
        .mod => .percent,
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
}

pub fn applyMutation(
    gpa: std.mem.Allocator,
    tree: std.zig.Ast,
    site: MutationSite,
    replacement_node_tag: NodeTag,
) ![]u8 {
    // Render the original AST to a normalized source string.
    const rendered = try tree.renderAlloc(gpa);
    defer gpa.free(rendered);

    // Re-parse the rendered source to get fresh token positions.
    const sentinel_rendered = try gpa.dupeZ(u8, rendered);
    defer gpa.free(sentinel_rendered);

    var rendered_tree = try std.zig.Ast.parse(gpa, sentinel_rendered, .zig);
    defer rendered_tree.deinit(gpa);

    // The node at the same index has the same main_token index,
    // now pointing into rendered_tree's token array.
    const token_start = rendered_tree.tokenStart(site.main_token);

    // Get lexemes for splice.
    const original_tok_tag = nodeTagToTokenTag(site.original_tag);
    const original_lexeme = original_tok_tag.lexeme().?;

    const replacement_tok_tag = nodeTagToTokenTag(replacement_node_tag);
    const replacement_lexeme = replacement_tok_tag.lexeme().?;

    // Splice: everything before + replacement + everything after original.
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(gpa, rendered[0..token_start]);
    try out.appendSlice(gpa, replacement_lexeme);
    try out.appendSlice(gpa, rendered[token_start + original_lexeme.len ..]);
    return out.toOwnedSlice(gpa);
}
