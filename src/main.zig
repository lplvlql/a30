const std = @import("std");
const packet = @import("packet.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const cmd = if (args.len > 1) args[1] else "help";

    if (std.mem.eql(u8, cmd, "help") or std.mem.eql(u8, cmd, "--help")) {
        std.debug.print(
            \\a30 — custom local sounds for the Soundcore Sleep A30 / A30 Special
            \\
            \\  a30 scan           list nearby A30 earbuds (not yet implemented)
            \\  a30 info           print earbud state via 01 01 (not yet implemented)
            \\  a30 local          switch to Local mode (not yet implemented)
            \\  a30 bluetooth      switch to Bluetooth mode (not yet implemented)
            \\  a30 upload FILE    store a sound on the earbuds (needs a capture first)
            \\
            \\See docs/viability.md. Packet framing lives in src/packet.zig.
            \\
        , .{});
        return;
    }

    if (std.mem.eql(u8, cmd, "scan") or std.mem.eql(u8, cmd, "info") or
        std.mem.eql(u8, cmd, "local") or std.mem.eql(u8, cmd, "bluetooth") or
        std.mem.eql(u8, cmd, "upload"))
    {
        std.debug.print("a30 {s}: not yet implemented — transport waits on the capture in docs/viability.md\n", .{cmd});
        std.process.exit(1);
    }

    std.debug.print("a30: unknown command '{s}' (try a30 help)\n", .{cmd});
    std.process.exit(2);
}

test {
    _ = packet;
}
