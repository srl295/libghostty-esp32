const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const ghostty = b.dependency("ghostty", .{
        .target = target,
        .optimize = optimize,
        .simd = false,
        .@"vt-features" = "-all",
    });

    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    root.addImport("ghostty-vt", ghostty.module("ghostty-vt"));
    addBooFrames(b, root, ghostty);

    const obj = b.addObject(.{
        .name = "app",
        .root_module = root,
    });
    const install = b.addInstallFile(obj.getEmittedBin(), "app.o");
    b.getInstallStep().dependOn(&install.step);

    const test_root = b.createModule(.{
        .root_source_file = b.path("src/ghostty_vt.zig"),
        .target = b.graph.host,
        .optimize = .Debug,
    });
    const ghostty_host = b.dependency("ghostty", .{
        .target = b.graph.host,
        .optimize = .Debug,
        .simd = false,
        .@"vt-features" = "-all",
    });
    test_root.addImport("ghostty-vt", ghostty_host.module("ghostty-vt"));
    addBooFrames(b, test_root, ghostty_host);

    const unit_tests = b.addTest(.{ .root_module = test_root });
    const run_unit_tests = b.addRunArtifact(unit_tests);
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_unit_tests.step);
}

fn addBooFrames(
    b: *std.Build,
    root: *std.Build.Module,
    ghostty: *std.Build.Dependency,
) void {
    // E-paper cannot refresh at +boo's 30 FPS, so sample the full animation
    // evenly while retaining its complete motion cycle.
    const names = [_][]const u8{
        "001", "009", "017", "025", "033", "041", "049", "057",
        "065", "073", "081", "089", "097", "105", "113", "121",
        "129", "137", "145", "153", "161", "169", "177", "185",
        "193", "201", "209", "217", "225", "233",
    };

    const generated = b.addWriteFiles();
    var source: std.ArrayList(u8) = .empty;
    source.appendSlice(b.allocator, "pub const frames = [_][]const u8{\n") catch @panic("OOM");

    for (names) |name| {
        const destination = b.fmt("frames/frame_{s}.txt", .{name});
        _ = generated.addCopyFile(
            ghostty.path(b.fmt("src/build/framegen/frames/frame_{s}.txt", .{name})),
            destination,
        );
        const line = std.fmt.allocPrint(
            b.allocator,
            "    @embedFile(\"{s}\"),\n",
            .{destination},
        ) catch @panic("OOM");
        source.appendSlice(b.allocator, line) catch @panic("OOM");
    }
    source.appendSlice(b.allocator, "};\n") catch @panic("OOM");

    const module_source = generated.add("boo_frames.zig", source.items);
    root.addAnonymousImport("boo-frames", .{ .root_source_file = module_source });
}
