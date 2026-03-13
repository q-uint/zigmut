const std = @import("std");
const ast_walker = @import("ast_walker.zig");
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
        std.debug.print("Usage: zigmut <source.zig> [--zig-exe <path>]\n", .{});
        std.process.exit(1);
    }

    const source_path = args[1];
    var zig_exe: []const u8 = "zig";
    {
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--zig-exe") and i + 1 < args.len) {
                zig_exe = args[i + 1];
                i += 1;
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

    for (sites) |site| {
        for (site.replacements) |replacement| {
            report.total += 1;

            const mutant_src = mutator.applyMutation(gpa, tree, site, replacement) catch |err| {
                std.debug.print("  [ERROR]         failed to apply mutation: {}\n", .{err});
                report.compile_errors += 1;
                continue;
            };
            defer gpa.free(mutant_src);

            const result = runner.runMutant(gpa, mutant_src, zig_exe) catch |err| {
                std.debug.print("  [ERROR]         failed to run mutant: {}\n", .{err});
                report.compile_errors += 1;
                continue;
            };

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
    }

    report.print();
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
