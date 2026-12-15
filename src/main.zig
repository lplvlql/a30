const std = @import("std");
const packet = @import("packet.zig");

extern fn a30_bt_open_session(
    on_data: *const fn (c_int, [*]const u8, c_int, ?*anyopaque) callconv(.c) void,
    ctx: ?*anyopaque,
    err_buf: [*]u8,
    err_len: c_int,
    timeout_sec: c_int,
) callconv(.c) c_int;
extern fn a30_bt_write_audio(data: [*]const u8, len: c_int) callconv(.c) c_int;
extern fn a30_bt_write_control(data: [*]const u8, len: c_int) callconv(.c) c_int;
extern fn a30_bt_pump(millis: c_int) callconv(.c) void;
extern fn a30_bt_session_failed() callconv(.c) c_int;
extern fn a30_bt_close_session() callconv(.c) void;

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

const ReplayCtx = struct {
    ack_counts: [256]u32,
    ctrl_count: u32,
};

fn onSessionData(kind: c_int, data: [*]const u8, len: c_int, raw_ctx: ?*anyopaque) callconv(.c) void {
    const ctx: *ReplayCtx = @ptrCast(@alignCast(raw_ctx.?));
    if (kind == 1 and len > 0) {
        ctx.ack_counts[data[0]] += 1;
    } else {
        ctx.ctrl_count += 1;
    }
}

fn errText(buf: []u8) []const u8 {
    return std.mem.sliceTo(buf, 0);
}

fn runReplay(alloc: std.mem.Allocator, io: std.Io, path: []const u8) !u8 {
    const file = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(8 * 1024 * 1024)) catch |e| {
        std.debug.print("a30 replay: cannot read {s}: {}\n", .{ path, e });
        return 1;
    };
    defer alloc.free(file);
    if (file.len < 4) {
        std.debug.print("a30 replay: {s} too short\n", .{path});
        return 1;
    }
    const count = std.mem.readInt(u32, file[0..4], .little);
    std.debug.print("replay: {d} records from {s}\n", .{ count, path });

    var ctx: ReplayCtx = undefined;
    @memset(&ctx.ack_counts, 0);
    ctx.ctrl_count = 0;
    var err_buf: [256]u8 = undefined;
    @memset(&err_buf, 0);
    if (a30_bt_open_session(onSessionData, &ctx, &err_buf, @intCast(err_buf.len), 30) != 0) {
        std.debug.print("a30 replay: open failed: {s}\n", .{errText(&err_buf)});
        return 1;
    }
    defer a30_bt_close_session();

    // Control preamble mirrored from the capture's pre-transfer
    // exchanges on conn 0x0018 (t=77.9-78.6): the audio begin (0x97)
    // is only acked after these. Best-effort: log and continue.
    const preamble = [_]struct { cmd: [2]u8, body: []const u8 }{
        .{ .cmd = .{ 0x01, 0x01 }, .body = &.{} },
        .{ .cmd = .{ 0x01, 0xA6 }, .body = &.{ 0xc7, 0x85, 0x20, 0x6b, 0x0a, 0xff, 0xff, 0xff, 0xff, 0x0a } },
        .{ .cmd = .{ 0x14, 0x02 }, .body = &.{} },
        .{ .cmd = .{ 0x14, 0x01 }, .body = &.{} },
        .{ .cmd = .{ 0x15, 0x03 }, .body = &.{} },
        .{ .cmd = .{ 0x05, 0x05 }, .body = &.{} },
    };
    for (preamble) |step| {
        const frame = packet.frameOutbound(alloc, step.cmd, step.body) catch continue;
        defer alloc.free(frame);
        _ = a30_bt_write_control(frame.ptr, @intCast(frame.len));
        a30_bt_pump(400);
    }
    std.debug.print("replay: preamble done, control notifications so far: {d}\n", .{ctx.ctrl_count});

    var off: usize = 4;
    var value_buf: [1024]u8 = undefined;
    var idx: u32 = 0;
    while (idx < count) : (idx += 1) {
        if (off + 5 > file.len) {
            std.debug.print("a30 replay: truncated manifest at record {d}\n", .{idx});
            return 1;
        }
        const op = file[off];
        const plen = std.mem.readInt(u32, file[off + 1 ..][0..4], .little);
        off += 5;
        if (off + plen > file.len or plen + 5 > value_buf.len) {
            std.debug.print("a30 replay: bad record {d} len {d}\n", .{ idx, plen });
            return 1;
        }
        value_buf[0] = op;
        std.mem.writeInt(u32, value_buf[1..5], plen, .little);
        @memcpy(value_buf[5 .. 5 + plen], file[off .. off + plen]);
        off += plen;
        if (a30_bt_write_audio(&value_buf, @intCast(plen + 5)) != 0) {
            std.debug.print("a30 replay: write failed at record {d}\n", .{idx});
            break;
        }
        // Pacing mirrors the capture: ~20 ms between data writes,
        // ~450 ms after each 0x82 checkpoint (83 ack), 250 ms after
        // session/init writes, 500 ms after 0x88/0x92 end writes.
        switch (op) {
            0x85 => a30_bt_pump(20),
            0x82 => a30_bt_pump(450),
            0x88, 0x92 => a30_bt_pump(500),
            else => a30_bt_pump(250),
        }
        if (idx % 64 == 0) std.debug.print("replay: {d}/{d} (op {X:0>2})\n", .{ idx, count, op });
        if (a30_bt_session_failed() != 0) {
            std.debug.print("a30 replay: session failed at record {d}\n", .{idx});
            break;
        }
    }
    a30_bt_pump(4000);
    std.debug.print("replay: ack counts (audio):", .{});
    for (ctx.ack_counts, 0..) |n, op| {
        if (n > 0) std.debug.print(" {X:0>2}={d}", .{ @as(u8, @intCast(op)), n });
    }
    std.debug.print("\nreplay: control notifications: {d}\n", .{ctx.ctrl_count});
    return if (a30_bt_session_failed() != 0) 1 else 0;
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
            \\  a30 replay [FILE]  resend a captured transfer manifest (default captures/replay.bin)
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
    if (std.mem.eql(u8, cmd, "replay")) {
        const path = if (args.len > 2) args[2] else "captures/replay.bin";
        return runReplay(alloc, init.io, path);
    }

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
