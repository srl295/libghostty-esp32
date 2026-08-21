const std = @import("std");
const epaper = @import("epaper.zig");
const ghostty_vt = @import("ghostty_vt.zig");
const idf = @import("idf.zig");

const tag = "libghostty-esp32";
const HardwareDisplay = epaper.Display(idf.Hal);

var hal: idf.Hal = .{};
var display: HardwareDisplay = .create(&hal);

// Keep libghostty-vt's diagnostic paths freestanding: ESP-IDF owns logging,
// and the firmware has no native stack-unwinding support.
pub const std_options: std.Options = .{
    .allow_stack_tracing = false,
    .logFn = espLog,
};

fn espLog(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    var buffer: [256]u8 = undefined;
    const message = std.fmt.bufPrint(&buffer, format, args) catch {
        idf.logError(tag, "log message exceeded 256 bytes");
        return;
    };
    const idf_level: idf.LogLevel = switch (level) {
        .err => .err,
        .warn => .warn,
        .info => .info,
        .debug => .debug,
    };
    idf.log(idf_level, @tagName(scope), message);
}

export fn app_main() callconv(.c) void {
    idf.logInfo(tag, "libghostty-vt on ESP32 (Zig)");

    display.initialize() catch |err| fail(err);

    ghostty_vt.run(&display) catch |err| fail(err);
}

fn fail(failure: anyerror) noreturn {
    idf.logError(tag, @errorName(failure));
    while (true) hal.yieldTick();
}
