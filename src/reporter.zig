const std = @import("std");

pub const Report = struct {
    total: u32 = 0,
    killed: u32 = 0,
    survived: u32 = 0,
    compile_errors: u32 = 0,
    timeouts: u32 = 0,

    pub fn score(self: Report) f64 {
        const valid = self.total - self.compile_errors - self.timeouts;
        if (valid == 0) return 0.0;
        return @as(f64, @floatFromInt(self.killed)) /
            @as(f64, @floatFromInt(valid)) * 100.0;
    }

    pub fn print(self: Report) void {
        std.debug.print(
            \\
            \\=== Mutation Score ===
            \\  Total mutants    : {d}
            \\  Killed           : {d}
            \\  Survived         : {d}
            \\  Compile errors   : {d}
            \\  Timeouts         : {d}
            \\  Score            : {d:.1}%
            \\
        , .{
            self.total,
            self.killed,
            self.survived,
            self.compile_errors,
            self.timeouts,
            self.score(),
        });
    }
};
