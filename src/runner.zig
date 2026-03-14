const std = @import("std");

pub const MutantResult = enum { killed, survived, compile_error, timeout };

pub const default_timeout_ns: u64 = 10 * std.time.ns_per_s;

var tmp_counter: std.atomic.Value(u64) = std.atomic.Value(u64).init(0);

pub fn runMutant(
    gpa: std.mem.Allocator,
    mutant_source: []const u8,
    zig_exe: []const u8,
    timeout_ns: u64,
) !MutantResult {
    const unique = tmp_counter.fetchAdd(1, .monotonic);
    var tmp_path_buf: [128]u8 = undefined;
    const tmp_path = std.fmt.bufPrint(
        &tmp_path_buf,
        "/tmp/zigmut_{d}_{d}.zig",
        .{ std.time.nanoTimestamp(), unique },
    ) catch unreachable;

    {
        const f = try std.fs.createFileAbsolute(tmp_path, .{});
        defer f.close();
        try f.writeAll(mutant_source);
    }
    defer std.fs.deleteFileAbsolute(tmp_path) catch {};

    return runTest(gpa, tmp_path, zig_exe, null, timeout_ns);
}

pub fn runCombinedMutant(
    gpa: std.mem.Allocator,
    source_path: []const u8,
    mutant_id: u32,
    zig_exe: []const u8,
    env: *std.process.EnvMap,
    timeout_ns: u64,
) !MutantResult {
    var id_buf: [20]u8 = undefined;
    const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{mutant_id}) catch unreachable;
    try env.put("ZIGMUT_ID", id_str);
    return runTest(gpa, source_path, zig_exe, env, timeout_ns);
}

fn compilesSuccessfully(
    gpa: std.mem.Allocator,
    path: []const u8,
    zig_exe: []const u8,
    env: ?*const std.process.EnvMap,
) bool {
    var child = std.process.Child.init(
        &.{ zig_exe, "test", path, "--test-no-exec" },
        gpa,
    );
    child.env_map = env;
    child.stdout_behavior = .Ignore;
    child.stderr_behavior = .Ignore;
    child.spawn() catch return false;
    const term = child.wait() catch return false;
    return switch (term) {
        .Exited => |code| code == 0,
        else => false,
    };
}

fn runTest(
    gpa: std.mem.Allocator,
    path: []const u8,
    zig_exe: []const u8,
    env: ?*const std.process.EnvMap,
    timeout_ns: u64,
) MutantResult {
    var child = std.process.Child.init(
        &.{ zig_exe, "test", path },
        gpa,
    );
    child.env_map = env;
    child.stdout_behavior = .Ignore;
    child.stderr_behavior = .Ignore;
    child.spawn() catch return .compile_error;

    var child_done = std.atomic.Value(bool).init(false);
    var timed_out = std.atomic.Value(bool).init(false);
    const watchdog = std.Thread.spawn(.{}, watchdogFn, .{
        child.id, timeout_ns, &child_done, &timed_out,
    }) catch null;

    const term = child.wait() catch {
        child_done.store(true, .release);
        return .compile_error;
    };
    child_done.store(true, .release);

    if (watchdog) |w| w.join();

    if (timed_out.load(.acquire)) return .timeout;

    return switch (term) {
        .Exited => |code| {
            if (code == 0) return .survived;
            if (!compilesSuccessfully(gpa, path, zig_exe, env))
                return .compile_error;
            return .killed;
        },
        .Signal => .killed,
        else => .compile_error,
    };
}

fn watchdogFn(
    pid: std.posix.pid_t,
    timeout_ns: u64,
    child_done: *std.atomic.Value(bool),
    timed_out: *std.atomic.Value(bool),
) void {
    const interval = 100 * std.time.ns_per_ms;
    var elapsed: u64 = 0;
    while (elapsed < timeout_ns) : (elapsed += interval) {
        if (child_done.load(.acquire)) return;
        std.Thread.sleep(interval);
    }
    if (child_done.load(.acquire)) return;
    timed_out.store(true, .release);
    std.posix.kill(pid, std.posix.SIG.KILL) catch {};
}
