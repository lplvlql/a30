const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "a30",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    // CoreBluetooth shim (src/bt_shim.m): the one platform-language file.
    exe.root_module.addCSourceFile(.{ .file = b.path("src/bt_shim.m"), .flags = &.{ "-ObjC" } });
    exe.root_module.linkFramework("Foundation", .{});
    exe.root_module.linkFramework("CoreBluetooth", .{});
    b.installArtifact(exe);

    const run_step = b.step("run", "Run the a30 CLI");
    run_step.dependOn(&b.addRunArtifact(exe).step);

    const test_step = b.step("test", "Run unit tests");
    const t = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    t.root_module.addCSourceFile(.{ .file = b.path("src/bt_shim.m"), .flags = &.{ "-ObjC" } });
    t.root_module.linkFramework("Foundation", .{});
    t.root_module.linkFramework("CoreBluetooth", .{});
    const run = b.addRunArtifact(t);
    test_step.dependOn(&run.step);
}
