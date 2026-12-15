const std = @import("std");
const packet = @import("packet.zig");

extern fn a30_bt_run(
    frame: [*]const u8,
    frame_len: c_int,
    on_data: *const fn ([*]const u8, c_int, ?*anyopaque) callconv(.c) c_int,
    ctx: ?*anyopaque,
    err_buf: [*]u8,
    err_len: c_int,
    timeout_sec: c_int,
) callconv(.c) c_int;

const InfoCtx = struct {
    alloc: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    state_body: ?[]u8 = null,
};

fn onNotify(data: [*]const u8, len: c_int, raw_ctx: ?*anyopaque) callconv(.c) c_int {
    const ctx: *InfoCtx = @ptrCast(@alignCast(raw_ctx.?));
    ctx.buf.appendSlice(ctx.alloc, data[0..@intCast(len)]) catch return 0;
    while (ctx.buf.items.len >= 10) {
        const pkt = packet.parseInbound(ctx.buf.items) catch return 0;
        if (!std.mem.eql(u8, &pkt.command, &.{ 0x01, 0x01 })) {
            // Skip this frame and keep waiting for the state reply.
            const total = pkt.body.len + 10;
            const rest = ctx.buf.items[total..];
            const keep = ctx.alloc.dupe(u8, rest) catch return 0;
            defer ctx.alloc.free(keep);
            ctx.buf.clearRetainingCapacity();
            ctx.buf.appendSlice(ctx.alloc, keep) catch return 0;
            continue;
        }
        if (pkt.body.len < 150) return 0;
        ctx.state_body = ctx.alloc.dupe(u8, pkt.body) catch return 0;
        return 1;
    }
    return 0;
}

fn printAscii(bytes: []const u8) void {
    for (bytes) |b| {
        std.debug.print("{c}", .{if (b >= 32 and b < 127) b else '?'});
    }
}

fn runInfo(alloc: std.mem.Allocator) !u8 {
    const frame = try packet.frameOutbound(alloc, .{ 0x01, 0x01 }, &.{});
    defer alloc.free(frame);

    var ctx = InfoCtx{ .alloc = alloc };
    defer {
        ctx.buf.deinit(alloc);
        if (ctx.state_body) |b| alloc.free(b);
    }
    var err_buf: [256]u8 = undefined;
    @memset(&err_buf, 0);
    const rc = a30_bt_run(
        frame.ptr,
        @intCast(frame.len),
        onNotify,
        &ctx,
        &err_buf,
        @intCast(err_buf.len),
        25,
    );
    if (rc != 0) {
        const msg_len = std.mem.indexOfScalar(u8, &err_buf, 0) orelse err_buf.len;
        std.debug.print("a30 info: {s}\n", .{err_buf[0..msg_len]});
        return 1;
    }
    const body = ctx.state_body.?;
    std.debug.print("firmware left=", .{});
    printAscii(body[4..9]);
    std.debug.print(" right=", .{});
    printAscii(body[9..14]);
    std.debug.print("\nserial=", .{});
    printAscii(body[14..30]);
    std.debug.print("\ncase firmware=", .{});
    printAscii(body[36..41]);
    std.debug.print("\nbattery raw left={d} right={d}\n", .{ body[2], body[3] });
    std.debug.print("source={s}\n", .{if (body[65] == 1) "Local" else "Bluetooth"});
    return 0;
}

pub fn main(init: std.process.Init) !u8 {
    const alloc = init.arena.allocator();
    const args = try init.minimal.args.toSlice(alloc);
    const cmd = if (args.len > 1) args[1] else "help";

    if (std.mem.eql(u8, cmd, "help") or std.mem.eql(u8, cmd, "--help")) {
        std.debug.print(
            \\a30 — custom local sounds for the Soundcore Sleep A30 / A30 Special
            \\
            \\  a30 info           read earbud state (01 01) over the control channel
            \\  a30 scan           list nearby A30 earbuds (not yet implemented)
            \\  a30 local          switch to Local mode (not yet implemented)
            \\  a30 bluetooth      switch to Bluetooth mode (not yet implemented)
            \\  a30 upload FILE    store a sound on the earbuds (needs replay work first)
            \\
            \\See docs/viability.md and docs/transfer.md.
            \\
        , .{});
        return 0;
    }

    if (std.mem.eql(u8, cmd, "info")) return runInfo(alloc);

    if (std.mem.eql(u8, cmd, "scan") or std.mem.eql(u8, cmd, "local") or
        std.mem.eql(u8, cmd, "bluetooth") or std.mem.eql(u8, cmd, "upload"))
    {
        std.debug.print("a30 {s}: not yet implemented — see docs/transfer.md for what blocks it\n", .{cmd});
        return 1;
    }

    std.debug.print("a30: unknown command '{s}' (try a30 help)\n", .{cmd});
    return 2;
}

test {
    _ = packet;
}
