const std = @import("std");

pub const NodeTag = std.zig.Ast.Node.Tag;

pub const MutationSite = struct {
    node_idx: u32,
    main_token: u32,
    original_tag: NodeTag,
    replacements: []const NodeTag,
};

pub fn collectMutations(
    gpa: std.mem.Allocator,
    tree: std.zig.Ast,
) ![]MutationSite {
    var sites: std.ArrayList(MutationSite) = .empty;
    const tags = tree.nodes.items(.tag);
    const main_tokens = tree.nodes.items(.main_token);

    for (tags, 0..) |tag, i| {
        const replacements: []const NodeTag = switch (tag) {
            .add => &.{ .sub, .mul, .div },
            .sub => &.{ .add, .mul, .div },
            .mul => &.{ .add, .sub, .div },
            .div => &.{ .mul, .add, .sub },
            .mod => &.{ .mul, .div },
            .add_wrap => &.{ .sub_wrap, .add },
            .sub_wrap => &.{ .add_wrap, .sub },
            .mul_wrap => &.{ .add_wrap, .mul },
            .add_sat => &.{ .add, .sub_sat },
            .sub_sat => &.{ .sub, .add_sat },
            .mul_sat => &.{ .mul, .add_sat },
            .equal_equal => &.{.bang_equal},
            .bang_equal => &.{.equal_equal},
            .less_than => &.{ .greater_than, .less_or_equal },
            .greater_than => &.{ .less_than, .greater_or_equal },
            .less_or_equal => &.{ .greater_or_equal, .less_than },
            .greater_or_equal => &.{ .less_or_equal, .greater_than },
            .bool_and => &.{.bool_or},
            .bool_or => &.{.bool_and},
            .bit_and => &.{ .bit_or, .bit_xor },
            .bit_or => &.{ .bit_and, .bit_xor },
            .bit_xor => &.{ .bit_and, .bit_or },
            .shl => &.{.shr},
            .shr => &.{.shl},
            .assign_add => &.{.assign_sub},
            .assign_sub => &.{.assign_add},
            .assign_mul => &.{.assign_div},
            .assign_div => &.{.assign_mul},
            else => continue,
        };

        try sites.append(gpa, .{
            .node_idx = @intCast(i),
            .main_token = main_tokens[i],
            .original_tag = tag,
            .replacements = replacements,
        });
    }

    return sites.toOwnedSlice(gpa);
}
