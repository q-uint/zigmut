const std = @import("std");
const ast_walker = @import("ast_walker.zig");
const codegen = @import("codegen.zig");
const mutator = @import("mutator.zig");
const runner = @import("runner.zig");
const reporter = @import("reporter.zig");

pub fn main() !void {
    var gpa_state: std.heap.GeneralPurposeAllocator(.{}) = .init;
    defer _ = gpa_state.deinit();
    const gpa = gpa_state.allocator();

    const args = try std.process.argsAlloc(gpa);
    defer std.process.argsFree(gpa, args);

    if (args.len < 2) {
        std.debug.print("Usage: zigmut <source.zig> [--zig-exe <path>] [--compile-once] [--timeout <secs>] [-j <N>] [--bench-output <path>]\n", .{});
        std.process.exit(1);
    }

    const source_path = args[1];
    var zig_exe: []const u8 = "zig";
    var bench_output: ?[]const u8 = null;
    var compile_once = false;
    var timeout_ns: u64 = runner.default_timeout_ns;
    var jobs: u32 = @intCast(std.Thread.getCpuCount() catch 1);
    {
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--zig-exe") and i + 1 < args.len) {
                zig_exe = args[i + 1];
                i += 1;
            } else if (std.mem.eql(u8, args[i], "--bench-output") and i + 1 < args.len) {
                bench_output = args[i + 1];
                i += 1;
            } else if (std.mem.eql(u8, args[i], "--timeout") and i + 1 < args.len) {
                const secs = std.fmt.parseUnsigned(u64, args[i + 1], 10) catch {
                    std.debug.print("Invalid timeout value: {s}\n", .{args[i + 1]});
                    std.process.exit(1);
                };
                timeout_ns = secs * std.time.ns_per_s;
                i += 1;
            } else if (std.mem.eql(u8, args[i], "-j") and i + 1 < args.len) {
                jobs = std.fmt.parseUnsigned(u32, args[i + 1], 10) catch {
                    std.debug.print("Invalid jobs value: {s}\n", .{args[i + 1]});
                    std.process.exit(1);
                };
                if (jobs == 0) jobs = 1;
                i += 1;
            } else if (std.mem.eql(u8, args[i], "--compile-once")) {
                compile_once = true;
            }
        }
    }

    std.debug.print("Parsing {s}...\n", .{source_path});
    const tree = try parseFile(gpa, source_path);
    defer {
        gpa.free(tree.source);
        var t = tree;
        t.deinit(gpa);
    }

    if (tree.errors.len > 0) {
        for (tree.errors) |parse_err| {
            std.debug.print("parse error: {s}\n", .{@tagName(parse_err.tag)});
        }
        std.process.exit(1);
    }

    const sites = try ast_walker.collectMutations(gpa, tree);
    defer gpa.free(sites);

    var total_mutants: u32 = 0;
    for (sites) |site| {
        total_mutants += @intCast(site.replacements.len);
    }
    std.debug.print("Found {d} mutation sites ({d} mutants)\n\n", .{ sites.len, total_mutants });

    var report: reporter.Report = .{};
    var timer = try std.time.Timer.start();

    if (compile_once) {
        try runCompileOnce(gpa, tree, sites, zig_exe, timeout_ns, jobs, &report);
    } else {
        runParallel(gpa, tree, sites, zig_exe, timeout_ns, jobs, &report);
    }

    const elapsed = timer.read();
    const elapsed_secs = @as(f64, @floatFromInt(elapsed)) / std.time.ns_per_s;
    report.print();
    std.debug.print("  Elapsed          : {d:.2}s\n", .{elapsed_secs});

    if (bench_output) |path| {
        writeBenchResult(gpa, path, source_path, report, elapsed_secs);
    }
}

const WorkItem = struct {
    site_idx: usize,
    replacement_idx: usize,
    mutant_id: u32,
};

const WorkerCtx = struct {
    next: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
    items: []const WorkItem,
    mutex: std.Thread.Mutex = .{},
    report: *reporter.Report,
    tree: std.zig.Ast,
    sites: []const ast_walker.MutationSite,
    zig_exe: []const u8,
    timeout_ns: u64,
    gpa: std.mem.Allocator,
    tmp_path: ?[]const u8 = null,
    skipped_ids: []const u32 = &.{},
};

fn workerFn(ctx: *WorkerCtx) void {
    var env: ?std.process.EnvMap = if (ctx.tmp_path != null)
        (std.process.getEnvMap(ctx.gpa) catch null)
    else
        null;
    defer if (env) |*e| e.deinit();

    while (true) {
        const idx = ctx.next.fetchAdd(1, .monotonic);
        if (idx >= ctx.items.len) break;

        const item = ctx.items[idx];
        const site = ctx.sites[item.site_idx];
        const replacement = site.replacements[item.replacement_idx];

        const result: runner.MutantResult = blk: {
            if (ctx.tmp_path) |tp| {
                if (!isSkipped(item.mutant_id, ctx.skipped_ids)) {
                    if (env) |*e| {
                        break :blk runner.runCombinedMutant(
                            ctx.gpa,
                            tp,
                            item.mutant_id,
                            ctx.zig_exe,
                            e,
                            ctx.timeout_ns,
                        ) catch .compile_error;
                    }
                }
            }
            const src = mutator.applyMutation(
                ctx.gpa,
                ctx.tree,
                site,
                replacement,
            ) catch break :blk .compile_error;
            defer ctx.gpa.free(src);
            break :blk runner.runMutant(
                ctx.gpa,
                src,
                ctx.zig_exe,
                ctx.timeout_ns,
            ) catch .compile_error;
        };

        ctx.mutex.lock();
        defer ctx.mutex.unlock();
        ctx.report.total += 1;
        printResult(result, ctx.report, ctx.tree, site, replacement);
    }
}

fn buildWorkItems(
    gpa: std.mem.Allocator,
    sites: []const ast_walker.MutationSite,
) ![]WorkItem {
    var count: usize = 0;
    for (sites) |site| count += site.replacements.len;

    const items = try gpa.alloc(WorkItem, count);
    var idx: usize = 0;
    var mutant_id: u32 = 1;
    for (sites, 0..) |site, si| {
        for (0..site.replacements.len) |ri| {
            items[idx] = .{ .site_idx = si, .replacement_idx = ri, .mutant_id = mutant_id };
            idx += 1;
            mutant_id += 1;
        }
    }
    return items;
}

fn spawnWorkers(gpa: std.mem.Allocator, ctx: *WorkerCtx, jobs: u32) void {
    const n: u32 = @min(jobs, @as(u32, @intCast(ctx.items.len)));
    if (n <= 1) {
        workerFn(ctx);
        return;
    }

    const threads = gpa.alloc(std.Thread, n) catch {
        workerFn(ctx);
        return;
    };
    defer gpa.free(threads);

    var spawned: usize = 0;
    for (threads[0..n]) |*t| {
        t.* = std.Thread.spawn(.{}, workerFn, .{ctx}) catch continue;
        spawned += 1;
    }
    for (threads[0..spawned]) |t| t.join();
}

fn runParallel(
    gpa: std.mem.Allocator,
    tree: std.zig.Ast,
    sites: []const ast_walker.MutationSite,
    zig_exe: []const u8,
    timeout_ns: u64,
    jobs: u32,
    report: *reporter.Report,
) void {
    const items = buildWorkItems(gpa, sites) catch {
        std.debug.print("  [ERROR] out of memory\n", .{});
        return;
    };
    defer gpa.free(items);

    var ctx: WorkerCtx = .{
        .items = items,
        .report = report,
        .tree = tree,
        .sites = sites,
        .zig_exe = zig_exe,
        .timeout_ns = timeout_ns,
        .gpa = gpa,
    };
    spawnWorkers(gpa, &ctx, jobs);
}

fn runCompileOnce(
    gpa: std.mem.Allocator,
    tree: std.zig.Ast,
    sites: []const ast_walker.MutationSite,
    zig_exe: []const u8,
    timeout_ns: u64,
    jobs: u32,
    report: *reporter.Report,
) !void {
    std.debug.print("Generating combined source...\n", .{});
    const combined = try codegen.generate(gpa, tree, sites);
    defer gpa.free(combined.source);
    defer gpa.free(combined.skipped_ids);

    std.debug.print("Combined source: {d} mutants embedded ({d} skipped)\n", .{
        combined.mutant_count,
        combined.skipped_ids.len,
    });

    const tmp_path = "/tmp/zigmut_combined.zig";
    {
        const f = try std.fs.createFileAbsolute(tmp_path, .{});
        defer f.close();
        try f.writeAll(combined.source);
    }
    defer std.fs.deleteFileAbsolute(tmp_path) catch {};

    var env = try std.process.getEnvMap(gpa);
    defer env.deinit();

    const check = runner.runCombinedMutant(gpa, tmp_path, 0, zig_exe, &env, timeout_ns) catch {
        return error.CompileFailed;
    };
    if (check == .compile_error) {
        std.debug.print("Combined source failed to compile.\n", .{});
        std.process.exit(1);
    }

    const items = try buildWorkItems(gpa, sites);
    defer gpa.free(items);

    var ctx: WorkerCtx = .{
        .items = items,
        .report = report,
        .tree = tree,
        .sites = sites,
        .zig_exe = zig_exe,
        .timeout_ns = timeout_ns,
        .gpa = gpa,
        .tmp_path = tmp_path,
        .skipped_ids = combined.skipped_ids,
    };
    spawnWorkers(gpa, &ctx, jobs);
}

fn isSkipped(id: u32, skipped_ids: []const u32) bool {
    for (skipped_ids) |sid| {
        if (sid == id) return true;
    }
    return false;
}

fn printResult(
    result: runner.MutantResult,
    report: *reporter.Report,
    tree: std.zig.Ast,
    site: ast_walker.MutationSite,
    replacement: ast_walker.NodeTag,
) void {
    switch (result) {
        .killed => {
            report.killed += 1;
            std.debug.print("  [KILLED]        ", .{});
        },
        .survived => {
            report.survived += 1;
            std.debug.print("  [SURVIVED] <<<  ", .{});
        },
        .compile_error => {
            report.compile_errors += 1;
            std.debug.print("  [COMPILE ERR]   ", .{});
        },
        .timeout => {
            report.timeouts += 1;
            std.debug.print("  [TIMEOUT]       ", .{});
        },
    }

    const loc = tree.tokenLocation(0, site.main_token);
    std.debug.print("line {d}: {s} -> {s}\n", .{
        loc.line + 1,
        @tagName(site.original_tag),
        @tagName(replacement),
    });
}

fn writeBenchResult(
    gpa: std.mem.Allocator,
    path: []const u8,
    source_path: []const u8,
    report: reporter.Report,
    elapsed_secs: f64,
) void {
    const commit_result = gitOutput(gpa, &.{ "git", "rev-parse", "--short", "HEAD" });
    const commit: []const u8 = commit_result orelse "unknown";
    defer if (commit_result != null) gpa.free(commit_result.?);

    const status_result = gitOutput(gpa, &.{ "git", "status", "--porcelain" });
    const status: []const u8 = status_result orelse "";
    defer if (status_result != null) gpa.free(status_result.?);
    const dirty: []const u8 = if (status.len > 0) "*" else "";

    const epoch: u64 = @intCast(@divTrunc(std.time.timestamp(), 1));
    const es = std.time.epoch.EpochSeconds{ .secs = epoch };
    const day = es.getEpochDay();
    const yd = day.calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();

    const f = std.fs.cwd().createFile(path, .{ .truncate = false }) catch return;
    defer f.close();
    f.seekFromEnd(0) catch {};
    var buf: [512]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "{d}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}  {s}{s}  {s}  mutants={d}  killed={d}  survived={d}  score={d:.1}%  elapsed={d:.2}s\n", .{
        yd.year,
        md.month.numeric(),
        md.day_index + 1,
        ds.getHoursIntoDay(),
        ds.getMinutesIntoHour(),
        ds.getSecondsIntoMinute(),
        commit,
        dirty,
        source_path,
        report.total,
        report.killed,
        report.survived,
        report.score(),
        elapsed_secs,
    }) catch return;
    f.writeAll(line) catch {};
}

fn gitOutput(gpa: std.mem.Allocator, argv: []const []const u8) ?[]u8 {
    const result = std.process.Child.run(.{
        .allocator = gpa,
        .argv = argv,
        .max_output_bytes = 4096,
    }) catch return null;
    defer gpa.free(result.stderr);
    if (result.term != .Exited or result.term.Exited != 0) {
        gpa.free(result.stdout);
        return null;
    }
    const trimmed = std.mem.trimRight(u8, result.stdout, "\n\r");
    if (trimmed.len == result.stdout.len) return result.stdout;
    const out = gpa.dupe(u8, trimmed) catch {
        gpa.free(result.stdout);
        return null;
    };
    gpa.free(result.stdout);
    return out;
}

fn parseFile(gpa: std.mem.Allocator, path: []const u8) !std.zig.Ast {
    const source = try std.fs.cwd().readFileAllocOptions(
        gpa,
        path,
        10 * 1024 * 1024,
        null,
        .@"1",
        0,
    );

    return std.zig.Ast.parse(gpa, source, .zig);
}
