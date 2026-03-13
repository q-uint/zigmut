const std = @import("std");

pub const MutantResult = enum { killed, survived, compile_error, timeout };

pub fn runMutant(
    gpa: std.mem.Allocator,
    mutant_source: []const u8,
    zig_exe: []const u8,
) !MutantResult {
    // Write to a uniquely named temp file.
    var tmp_path_buf: [128]u8 = undefined;
    const tmp_path = std.fmt.bufPrint(
        &tmp_path_buf,
        "/tmp/zigmut_{d}.zig",
        .{std.time.nanoTimestamp()},
    ) catch unreachable;

    {
        const f = try std.fs.createFileAbsolute(tmp_path, .{});
        defer f.close();
        try f.writeAll(mutant_source);
    }
    defer std.fs.deleteFileAbsolute(tmp_path) catch {};

    const result = std.process.Child.run(.{
        .allocator = gpa,
        .argv = &.{ zig_exe, "test", tmp_path },
        .max_output_bytes = 1024 * 1024,
    }) catch {
        return .compile_error;
    };
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);

    return switch (result.term) {
        .Exited => |code| if (code == 0) .survived else .killed,
        else => .compile_error,
    };
}
