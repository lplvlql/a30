const std = @import("std");

pub fn build(b: *std.Build) void {
    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
        .link_libc = true,
    });
    // CoreBluetooth shim (src/bt_shim.m): the one platform-language file.
    mod.addCSourceFile(.{ .file = b.path("src/bt_shim.m"), .flags = &.{"-ObjC"} });
    // Release builds cross-compile both Mac archs against the SDK:
    // `-Dsdk="$(xcrun --show-sdk-path)"` (AGENTS.md, Commands).
    if (b.option([]const u8, "sdk", "macOS SDK path, for cross-arch builds")) |sdk| {
        mod.addFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System/Library/Frameworks" }) });
        mod.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr/include" }) });
        mod.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr/lib" }) });
    }
    mod.linkFramework("Foundation", .{});
    mod.linkFramework("CoreBluetooth", .{});

    const exe = b.addExecutable(.{ .name = "a30", .root_module = mod });
    b.installArtifact(exe);
    b.step("run", "Run the a30 CLI").dependOn(&b.addRunArtifact(exe).step);
    b.step("test", "Run unit tests").dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = mod })).step);
}
