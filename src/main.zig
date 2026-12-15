const std = @import("std");
const packet = @import("packet.zig");

extern fn clock_gettime(clk_id: c_int, tp: *[2]i64) c_int;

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
    first_ms: u64 = 0,
    committed: bool = false,
};

fn onSessionData(kind: c_int, data: [*]const u8, len: c_int, raw_ctx: ?*anyopaque) callconv(.c) void {
    const ctx: *ReplayCtx = @ptrCast(@alignCast(raw_ctx.?));
    if (kind == 1 and len > 0) {
        ctx.ack_counts[data[0]] += 1;
        // Commit ack: 0x93 with status byte 01 means the earbuds stored the sound.
        if (data[0] == 0x93 and len >= 2 and data[1] == 1) ctx.committed = true;
        var ts: [2]i64 = .{ 0, 0 };
        _ = clock_gettime(1, &ts); // CLOCK_MONOTONIC
        const sec_ms: u64 = @as(u64, @bitCast(ts[0])) *% 1000;
        const nsec_ms: u64 = @divTrunc(@as(u64, @bitCast(ts[1])), 1_000_000);
        const now_ms: u64 = sec_ms +% nsec_ms;
        if (ctx.first_ms == 0) ctx.first_ms = now_ms;
        std.debug.print("ack t={d}ms op={X:0>2} len={d} hex=", .{ now_ms -% ctx.first_ms, data[0], len });
        for (data[0..@intCast(len)]) |b| std.debug.print("{X:0>2}", .{b});
        std.debug.print("\n", .{});
    } else {
        ctx.ctrl_count += 1;
    }
}

fn errText(buf: []u8) []const u8 {
    return std.mem.sliceTo(buf, 0);
}

fn crc32(data: []const u8) u32 {
    var crc: u32 = 0xFFFF_FFFF;
    for (data) |b| {
        crc ^= b;
        for (0..8) |_| crc = (crc >> 1) ^ (if (crc & 1 != 0) @as(u32, 0xEDB8_8320) else 0);
    }
    return ~crc;
}

fn crc16(data: []const u8) u16 {
    var crc: u16 = 0;
    for (data) |b| {
        crc ^= @as(u16, b) << 8;
        for (0..8) |_| crc = (if (crc & 0x8000 != 0) (crc << 1) ^ 0x1021 else crc << 1);
    }
    return crc;
}

const Rec = struct { op: u8, payload: []const u8 };

fn sendRecords(alloc: std.mem.Allocator, recs: []const Rec) !u8 {
    var ctx: ReplayCtx = undefined;
    @memset(&ctx.ack_counts, 0);
    ctx.ctrl_count = 0;
    ctx.first_ms = 0;
    ctx.committed = false;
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

    var value_buf: [1024]u8 = undefined;
    for (recs, 0..) |rec, idx| {
        const ack83_before = ctx.ack_counts[0x83];
        const plen = rec.payload.len;
        if (plen + 5 > value_buf.len) {
            std.debug.print("send: record {d} too long ({d} bytes)\n", .{ idx, plen });
            return 1;
        }
        value_buf[0] = rec.op;
        std.mem.writeInt(u32, value_buf[1..5], @intCast(plen), .little);
        @memcpy(value_buf[5 .. 5 + plen], rec.payload);
        if (a30_bt_write_audio(&value_buf, @intCast(plen + 5)) != 0) {
            std.debug.print("send: write failed at record {d}\n", .{idx});
            break;
        }
        // Pacing: short pump between data writes; after each 0x82
        // checkpoint wait for its 0x83 ack (up to 2 s) instead of a
        // fixed delay, so long files finish before the earbuds sleep.
        switch (rec.op) {
            0x85 => a30_bt_pump(8),
            0x82 => {
                var waited: c_int = 0;
                while (ctx.ack_counts[0x83] == ack83_before and waited < 2000) {
                    a30_bt_pump(30);
                    waited += 30;
                    if (a30_bt_session_failed() != 0) break;
                }
                if (ctx.ack_counts[0x9A] == 0 and ctx.ctrl_count <= 1) {
                    std.debug.print("send: earbuds not responding — wake them (lid cycle) and retry\n", .{});
                    return 1;
                }
            },
            0x88, 0x92 => a30_bt_pump(500),
            else => a30_bt_pump(250),
        }
        if (idx % 64 == 0) std.debug.print("send: {d}/{d} (op {X:0>2})\n", .{ idx, recs.len, rec.op });
        if (a30_bt_session_failed() != 0) {
            std.debug.print("send: session failed at record {d}\n", .{idx});
            break;
        }
    }
    a30_bt_pump(4000);
    std.debug.print("replay: ack counts (audio):", .{});
    for (ctx.ack_counts, 0..) |n, op| {
        if (n > 0) std.debug.print(" {X:0>2}={d}", .{ @as(u8, @intCast(op)), n });
    }
    std.debug.print("\nreplay: control notifications: {d}\n", .{ctx.ctrl_count});
    if (a30_bt_session_failed() != 0) return 1;
    if (ctx.committed) {
        std.debug.print("a30: earbuds accepted and stored the sound (commit ack 0x93)\n", .{});
        return 0;
    }
    std.debug.print("a30: no commit ack (0x93) from the earbuds — the sound was NOT stored. Wake the earbuds (open/plug in the case, lid cycle) and retry.\n", .{});
    return 1;
}

fn runReplay(alloc: std.mem.Allocator, io: std.Io, path: []const u8) !u8 {
    const file = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(16 * 1024 * 1024)) catch |e| {
        std.debug.print("a30 replay: cannot read {s}: {}\n", .{ path, e });
        return 1;
    };
    if (file.len < 4) {
        std.debug.print("a30 replay: {s} too short\n", .{path});
        return 1;
    }
    const count = std.mem.readInt(u32, file[0..4], .little);
    std.debug.print("replay: {d} records from {s}\n", .{ count, path });
    var recs: std.ArrayList(Rec) = .empty;
    var off: usize = 4;
    for (0..count) |idx| {
        if (off + 5 > file.len) {
            std.debug.print("a30 replay: truncated manifest at record {d}\n", .{idx});
            return 1;
        }
        const op = file[off];
        const plen = std.mem.readInt(u32, file[off + 1 ..][0..4], .little);
        off += 5;
        if (off + plen > file.len) {
            std.debug.print("a30 replay: bad record {d} len {d}\n", .{ idx, plen });
            return 1;
        }
        recs.append(alloc, .{ .op = op, .payload = file[off .. off + plen] }) catch return 1;
        off += plen;
    }
    return sendRecords(alloc, recs.items);
}

fn runUpload(alloc: std.mem.Allocator, io: std.Io, wav_path: []const u8, name_opt: ?[]const u8) !u8 {
    const enc = std.process.run(alloc, io, .{
        .argv = &.{ "ffmpeg", "-hide_banner", "-loglevel", "error", "-i", wav_path, "-ar", "16000", "-ac", "1", "-f", "sbc", "-" },
    }) catch |e| {
        std.debug.print("a30 upload: cannot run ffmpeg ({}) — is ffmpeg installed?\n", .{e});
        return 1;
    };
    switch (enc.term) {
        .exited => |code| if (code != 0) {
            std.debug.print("a30 upload: ffmpeg failed on {s}:\n{s}\n", .{ wav_path, enc.stderr });
            return 1;
        },
        else => {
            std.debug.print("a30 upload: ffmpeg did not exit normally\n", .{});
            return 1;
        },
    }
    var sbc = enc.stdout;
    if (sbc.len == 0 or sbc.len % 128 != 0) {
        std.debug.print("a30 upload: ffmpeg produced {d} bytes, not whole 128-byte SBC frames\n", .{sbc.len});
        return 1;
    }
    // The earbuds reject odd frame counts at commit (0x84 status 07,
    // verified on hardware): drop the final 8 ms frame to stay even.
    if (sbc.len % 256 != 0) sbc = sbc[0 .. sbc.len - 128];
    const frames = sbc.len / 128;
    // 60 s is the longest length proven on hardware; longer files die
    // mid-transfer at the ~1 MiB storage slot (see docs/transfer.md).
    if (frames > 7500) {
        std.debug.print("a30 upload: warning: this file is over 60 seconds; the earbuds' storage may reject it mid-transfer. Trim it to 60 s or under for a reliable upload.\n", .{});
    }

    const name = name_opt orelse blk: {
        var base = wav_path;
        if (std.mem.lastIndexOfScalar(u8, base, '/')) |i| base = base[i + 1 ..];
        if (std.mem.lastIndexOfScalar(u8, base, '.')) |i| base = base[0..i];
        break :blk base;
    };

    var meta: [256]u8 = @splat(0);
    @memcpy(meta[0..4], "1166");
    meta[5] = 0x10;
    meta[6] = 0x01;
    meta[8] = 0x0e;
    meta[9] = 0x20;
    meta[10] = 0x43;
    meta[16] = 0x02;
    const name_len = @min(name.len, 63);
    @memcpy(meta[24 .. 24 + name_len], name[0..name_len]);
    std.mem.writeInt(u16, meta[89..91], @intCast(frames / 2), .little);
    std.mem.writeInt(u32, meta[92..96], 128, .little);
    std.mem.writeInt(u32, meta[96..100], 16000, .little);
    std.mem.writeInt(u32, meta[104..108], 256, .little);
    std.mem.writeInt(u16, meta[108..110], crc16(sbc), .little);
    std.mem.writeInt(u16, meta[110..112], crc16(meta[0..110]), .little);

    const stream = try alloc.alloc(u8, 256 + sbc.len);
    @memcpy(stream[0..256], &meta);
    @memcpy(stream[256..], sbc);
    std.debug.print("upload: {s} as \"{s}\": {d} frames ({d:.1} s), stream {d} bytes\n", .{ wav_path, name[0..name_len], frames, @as(f64, @floatFromInt(frames)) * 128.0 / 16000.0, stream.len });

    var recs: std.ArrayList(Rec) = .empty;
    try recs.append(alloc, .{ .op = 0x99, .payload = &.{ 0, 0, 0, 1 } });
    try recs.append(alloc, .{ .op = 0x97, .payload = &.{0x0A} });
    try recs.append(alloc, .{ .op = 0x90, .payload = &.{0x00} });
    var p8c: [44]u8 = @splat(0);
    @memcpy(p8c[0..4], "BEST");
    p8c[36] = 1;
    p8c[37] = 2;
    p8c[38] = 3;
    p8c[39] = 4;
    p8c[40] = 4;
    p8c[41] = 0x96;
    p8c[42] = 0xce;
    p8c[43] = 0xfd;
    try recs.append(alloc, .{ .op = 0x8C, .payload = &p8c });
    var p80: [12]u8 = undefined;
    @memcpy(p80[0..4], "BEST");
    std.mem.writeInt(u32, p80[4..8], @intCast(stream.len), .little);
    std.mem.writeInt(u32, p80[8..12], crc32(stream), .little);
    try recs.append(alloc, .{ .op = 0x80, .payload = &p80 });
    var p86: [92]u8 = @splat(0);
    std.mem.writeInt(u32, p86[0..4], 88, .little);
    @memcpy(p86[4..7], sbc[sbc.len - 4 ..][0..3]);
    std.mem.writeInt(u32, p86[88..92], crc32(p86[0..88]), .little);
    try recs.append(alloc, .{ .op = 0x86, .payload = &p86 });

    var off: usize = 0;
    while (off < stream.len) {
        const wlen = @min(8192, stream.len - off);
        var coff: usize = off;
        while (coff < off + wlen) {
            const clen = @min(504, off + wlen - coff);
            try recs.append(alloc, .{ .op = 0x85, .payload = stream[coff .. coff + clen] });
            coff += clen;
        }
        const p82 = try alloc.alloc(u8, 8);
        @memcpy(p82[0..4], "BEST");
        std.mem.writeInt(u32, p82[4..8], crc32(stream[off .. off + wlen]), .little);
        try recs.append(alloc, .{ .op = 0x82, .payload = p82 });
        off += wlen;
    }
    try recs.append(alloc, .{ .op = 0x88, .payload = &.{} });
    try recs.append(alloc, .{ .op = 0x92, .payload = "BEST" });
    return sendRecords(alloc, recs.items);
}

pub fn main(init: std.process.Init) !u8 {
    const alloc = init.arena.allocator();
    const args = try init.minimal.args.toSlice(alloc);
    const cmd = if (args.len > 1) args[1] else "help";

    if (std.mem.eql(u8, cmd, "help") or std.mem.eql(u8, cmd, "--help")) {
        std.debug.print(
            \\a30 — put any audio file on the Soundcore Sleep A30 / A30 Special
            \\earbuds for Local mode, no phone or Soundcore app needed.
            \\
            \\  a30 upload FILE [NAME]  store FILE on the earbuds (NAME defaults
            \\                          to the file name; keep loops to 60 s or under)
            \\  a30 info                read earbud state (firmware, battery, source)
            \\
            \\Requirements: macOS, earbuds paired to this Mac (see README.md).
            \\The earbuds must be awake for the transfer: open case, plugged in,
            \\next to the Mac. Success prints "earbuds accepted and stored".
            \\
            \\Advanced: a30 replay [FILE] resends a captured transfer manifest
            \\(default captures/replay.bin) — research tool, not needed to upload.
            \\See README.md and docs/transfer.md.
            \\
        , .{});
        return 0;
    }

    if (std.mem.eql(u8, cmd, "info")) return runInfo(alloc);
    if (std.mem.eql(u8, cmd, "replay")) {
        const path = if (args.len > 2) args[2] else "captures/replay.bin";
        return runReplay(alloc, init.io, path);
    }

    if (std.mem.eql(u8, cmd, "upload")) {
        if (args.len < 3) {
            std.debug.print("a30 upload: usage: a30 upload FILE.wav [NAME]\n", .{});
            return 1;
        }
        return runUpload(alloc, init.io, args[2], if (args.len > 3) args[3] else null);
    }

    std.debug.print("a30: unknown command '{s}' (try a30 help)\n", .{cmd});
    return 2;
}

test {
    _ = packet;
}

test "crc32 check value" {
    try std.testing.expectEqual(@as(u32, 0xCBF4_3926), crc32("123456789"));
}

test "crc16 check value" {
    // CRC-16/XMODEM check value.
    try std.testing.expectEqual(@as(u16, 0x31C3), crc16("123456789"));
}
