const std = @import("std");
const packet = @import("packet.zig");
const sbc_enc = @import("sbc.zig");

extern fn a30_bt_open_session(
    on_data: *const fn (c_int, [*]const u8, c_int, ?*anyopaque) callconv(.c) void,
    ctx: ?*anyopaque,
    err_buf: [*]u8,
    err_len: c_int,
    timeout_sec: c_int,
) callconv(.c) c_int;
extern fn a30_bt_write_audio(data: [*]const u8, len: c_int) callconv(.c) c_int;
extern fn a30_bt_write_control(data: [*]const u8, len: c_int) callconv(.c) c_int;
extern fn a30_bt_wait(cond: *const fn (?*anyopaque) callconv(.c) c_int, arg: ?*anyopaque, millis: c_int) callconv(.c) c_int;
extern fn a30_bt_can_write() callconv(.c) c_int;
extern fn a30_bt_close_session() callconv(.c) void;

/// Longest wait for any one reply or for CoreBluetooth to take a write.
/// An upper bound, not a delay: every wait ends on the event itself.
const reply_timeout_ms = 5000;
/// The control preamble is best-effort: an unanswered command moves on
/// after this.
const preamble_timeout_ms = 1000;

/// Replies seen so far: a count per audio opcode with the last status
/// byte, the command of the last control reply, and whether the
/// earbuds refused the sound (latched for the whole upload).
const SendCtx = struct {
    count: [256]u32 = @splat(0),
    status: [256]u8 = @splat(0),
    ctrl_count: u32 = 0,
    ctrl_cmd: [2]u8 = .{ 0, 0 },
    refused: bool = false,
};

/// Replies whose status byte is known: 01 is success, anything else a
/// refusal (docs/transfer.md). Others (0x9A, 0x8D, 0x83) are opaque.
fn hasStatus(op: u8) bool {
    return switch (op) {
        0x98, 0x91, 0x87, 0x84, 0x93 => true,
        else => false,
    };
}

fn onSessionData(kind: c_int, data_ptr: [*]const u8, len: c_int, raw_ctx: ?*anyopaque) callconv(.c) void {
    const ctx: *SendCtx = @ptrCast(@alignCast(raw_ctx.?));
    const data = data_ptr[0..@intCast(len)];
    if (kind == 1) {
        // Record framing: op, u32 LE payload length, payload; the status is the first payload byte.
        if (data.len < 5 or std.mem.readInt(u32, data[1..5], .little) != data.len - 5) return;
        const op = data[0];
        if (hasStatus(op)) {
            if (data.len < 6) return;
            if (data[5] != 1) ctx.refused = true;
        }
        ctx.status[op] = if (data.len >= 6) data[5] else 0;
        ctx.count[op] += 1;
    } else if (data.len >= 7 and std.mem.eql(u8, data[0..5], &.{ 0x09, 0xFF, 0x00, 0x00, 0x01 })) {
        // Control reply: 09 FF 00 00 01, then the command it answers.
        ctx.ctrl_count += 1;
        ctx.ctrl_cmd = .{ data[5], data[6] };
    }
}

/// The audio reply each request gets (docs/transfer.md, Session);
/// null for the stream header and data writes, which get none.
fn replyTo(op: u8) ?u8 {
    return switch (op) {
        0x99, 0x97, 0x90, 0x8C, 0x86, 0x82, 0x92 => op + 1,
        0x88 => 0x84,
        else => null,
    };
}

const Want = struct { ctx: *SendCtx, op: u8, before: u32 };

/// True once the wanted reply arrives or the earbuds refuse.
fn replied(raw: ?*anyopaque) callconv(.c) c_int {
    const w: *Want = @ptrCast(@alignCast(raw.?));
    return @intFromBool(w.ctx.count[w.op] > w.before or w.ctx.refused);
}

const CtrlWant = struct { ctx: *SendCtx, before: u32, cmd: [2]u8 };

/// True once CoreBluetooth can take the next write or the earbuds refuse.
fn writable(raw: ?*anyopaque) callconv(.c) c_int {
    const ctx: *SendCtx = @ptrCast(@alignCast(raw.?));
    return @intFromBool(a30_bt_can_write() != 0 or ctx.refused);
}

fn ctrlReplied(raw: ?*anyopaque) callconv(.c) c_int {
    const w: *CtrlWant = @ptrCast(@alignCast(raw.?));
    return @intFromBool(w.ctx.ctrl_count > w.before and std.mem.eql(u8, &w.ctx.ctrl_cmd, &w.cmd));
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

const wake_hint = "Wake them (close and open the case lid, case plugged in) and try again.";

fn sendRecords(alloc: std.mem.Allocator, recs: []const Rec) !u8 {
    var ctx: SendCtx = .{};
    var err_buf: [256]u8 = undefined;
    @memset(&err_buf, 0);
    if (a30_bt_open_session(onSessionData, &ctx, &err_buf, @intCast(err_buf.len), 30) != 0) {
        std.debug.print("a30: can't reach the earbuds ({s}). Open the case, plug it in, keep it next to the Mac and try again.\n", .{errText(&err_buf)});
        return 1;
    }
    defer a30_bt_close_session();

    // Control preamble from the capture's pre-transfer exchanges: the
    // audio begin (0x97) is only acked after these. Each waits for the
    // reply naming its command, as in the capture.
    const preamble = [_]struct { cmd: [2]u8, body: []const u8 }{
        .{ .cmd = .{ 0x01, 0x01 }, .body = &.{} },
        .{ .cmd = .{ 0x01, 0xA6 }, .body = &.{ 0xc7, 0x85, 0x20, 0x6b, 0x0a, 0xff, 0xff, 0xff, 0xff, 0x0a } },
        .{ .cmd = .{ 0x14, 0x02 }, .body = &.{} },
        .{ .cmd = .{ 0x14, 0x01 }, .body = &.{} },
        .{ .cmd = .{ 0x15, 0x03 }, .body = &.{} },
        .{ .cmd = .{ 0x05, 0x05 }, .body = &.{} },
    };
    for (preamble) |step| {
        const frame = try packet.frameOutbound(alloc, step.cmd, step.body);
        defer alloc.free(frame);
        var want: CtrlWant = .{ .ctx = &ctx, .before = ctx.ctrl_count, .cmd = step.cmd };
        switch (a30_bt_wait(writable, &ctx, reply_timeout_ms)) {
            1 => {},
            0 => return stopped("the Mac's Bluetooth stopped taking data", .start),
            else => return lost(),
        }
        if (a30_bt_write_control(frame.ptr, @intCast(frame.len)) != 0) return lost();
        if (a30_bt_wait(ctrlReplied, &want, preamble_timeout_ms) < 0) return lost();
    }

    var windows: usize = 0;
    for (recs) |rec| windows += @intFromBool(rec.op == 0x82);
    var window: usize = 0;
    var value_buf: [1024]u8 = undefined;
    for (recs) |rec| {
        const phase: Phase = if (window == 0 and rec.op != 0x85 and rec.op != 0x82) .start else if (window == windows) .finish else .{ .part = .{ window + 1, windows } };
        // Every write goes when CoreBluetooth can take it.
        const ready = a30_bt_wait(writable, &ctx, reply_timeout_ms);
        if (ctx.refused) return stopped("the earbuds refused the sound", phase);
        switch (ready) {
            1 => {},
            0 => return stopped("the Mac's Bluetooth stopped taking data", phase),
            else => return lost(),
        }
        const plen = rec.payload.len;
        std.debug.assert(plen + 5 <= value_buf.len); // records are built at most 504 bytes
        value_buf[0] = rec.op;
        std.mem.writeInt(u32, value_buf[1..5], @intCast(plen), .little);
        @memcpy(value_buf[5 .. 5 + plen], rec.payload);
        const reply = replyTo(rec.op) orelse {
            if (a30_bt_write_audio(&value_buf, @intCast(plen + 5)) != 0) return lost();
            continue;
        };
        var want: Want = .{ .ctx = &ctx, .op = reply, .before = ctx.count[reply] };
        if (a30_bt_write_audio(&value_buf, @intCast(plen + 5)) != 0) return lost();
        switch (a30_bt_wait(replied, &want, reply_timeout_ms)) {
            1 => {},
            0 => return stopped("no reply in 5 s", phase),
            else => return lost(),
        }
        if (ctx.refused) return stopped("the earbuds refused the sound", phase);
        if (rec.op == 0x82) {
            window += 1;
            std.debug.print("\ra30: sending {d}%", .{window * 100 / windows});
        }
    }
    std.debug.print("\n", .{});
    if (ctx.status[0x93] == 1) {
        std.debug.print("a30: done. The earbuds stored the sound; switch to Local mode to hear it.\n", .{});
        return 0;
    }
    std.debug.print("a30: the earbuds didn't store the sound. " ++ wake_hint ++ "\n", .{});
    return 1;
}

fn lost() u8 {
    std.debug.print("\na30: the earbuds disconnected. " ++ wake_hint ++ "\n", .{});
    return 1;
}

const Phase = union(enum) { start, part: [2]usize, finish };

fn stopped(why: []const u8, phase: Phase) u8 {
    switch (phase) {
        .start => std.debug.print("\na30: stopped while starting: {s}. ", .{why}),
        .part => |p| std.debug.print("\na30: stopped at part {d} of {d}: {s}. ", .{ p[0], p[1], why }),
        .finish => std.debug.print("\na30: stopped while finishing: {s}. ", .{why}),
    }
    std.debug.print(wake_hint ++ "\n", .{});
    return 1;
}

/// Converts any sound macOS reads to 16 kHz mono 16-bit WAV with the
/// built-in afconvert, through a temporary folder.
fn readAsPcm(alloc: std.mem.Allocator, io: std.Io, path: []const u8) ?[]u8 {
    const tmp = std.process.run(alloc, io, .{ .argv = &.{ "/usr/bin/mktemp", "-d" } }) catch return null;
    if (tmp.term != .exited or tmp.term.exited != 0) return null;
    const dir = std.mem.trimEnd(u8, tmp.stdout, "\n");
    if (dir.len == 0) return null;
    defer std.Io.Dir.cwd().deleteTree(io, dir) catch {};
    const out = std.fmt.allocPrint(alloc, "{s}/a30.wav", .{dir}) catch return null;
    const conv = std.process.run(alloc, io, .{
        .argv = &.{ "/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", path, out },
    }) catch return null;
    if (conv.term != .exited or conv.term.exited != 0) return null;
    return std.Io.Dir.cwd().readFileAlloc(io, out, alloc, .limited(64 << 20)) catch null;
}

/// The data chunk of a 16 kHz mono 16-bit PCM WAV, or null.
fn pcmSamples(wav: []const u8) ?[]const u8 {
    if (wav.len < 12 or !std.mem.eql(u8, wav[0..4], "RIFF") or !std.mem.eql(u8, wav[8..12], "WAVE")) return null;
    var fmt_ok = false;
    var i: usize = 12;
    while (i + 8 <= wav.len) {
        const id = wav[i..][0..4];
        const len = std.mem.readInt(u32, wav[i + 4 ..][0..4], .little);
        const body = wav[i + 8 ..];
        if (len > body.len) return null;
        if (std.mem.eql(u8, id, "fmt ")) {
            if (len < 16) return null;
            fmt_ok = std.mem.readInt(u16, body[0..2], .little) == 1 and
                std.mem.readInt(u16, body[2..4], .little) == 1 and
                std.mem.readInt(u32, body[4..8], .little) == 16000 and
                std.mem.readInt(u16, body[12..14], .little) == 2 and
                std.mem.readInt(u16, body[14..16], .little) == 16;
        } else if (std.mem.eql(u8, id, "data")) {
            if (!fmt_ok or len < 2 or len % 2 != 0) return null;
            return body[0..len];
        }
        i += 8 + len + (len & 1);
    }
    return null;
}

fn nameLength(name: []const u8) usize {
    if (name.len <= 63) return name.len;
    var end: usize = 63;
    while (end > 0 and name[end] & 0xc0 == 0x80) end -= 1;
    return end;
}

test "the name field never cuts through a UTF-8 character" {
    const prefix = "12345678901234567890123456789012345678901234567890123456789012";
    try std.testing.expectEqual(prefix.len, nameLength(prefix ++ "é"));
    try std.testing.expectEqual(63, nameLength(prefix ++ "aé"));
}

fn runUpload(alloc: std.mem.Allocator, io: std.Io, wav_path: []const u8, name_opt: ?[]const u8) !u8 {
    const wav = readAsPcm(alloc, io, wav_path) orelse {
        std.debug.print("a30: couldn't read {s} as a sound. Try a WAV, MP3, M4A or AIFF file.\n", .{wav_path});
        return 1;
    };
    const pcm = pcmSamples(wav) orelse {
        std.debug.print("a30: {s} has no sound in it.\n", .{wav_path});
        return 1;
    };
    // 60 s (7,500 frames of 8 ms) is a safety cap: 60 s works, 120 s
    // died partway, nothing between was tried (docs/transfer.md).
    if (pcm.len / 2 > 7500 * sbc_enc.samples_per_frame) {
        std.debug.print("a30: {s} is longer than 60 seconds, the most a30 sends. Trim it and try again.\n", .{wav_path});
        return 1;
    }
    const samples = try alloc.alloc(i16, pcm.len / 2);
    for (samples, 0..) |*s, i| s.* = std.mem.readInt(i16, pcm[i * 2 ..][0..2], .little);
    var sbc = try sbc_enc.encode(alloc, samples);
    // The earbuds reject odd frame counts at commit (0x84 status 07,
    // verified on hardware): drop the final 8 ms frame to stay even.
    if (sbc.len % 256 != 0) sbc = sbc[0 .. sbc.len - 128];
    if (sbc.len == 0) {
        std.debug.print("a30: {s} is too short.\n", .{wav_path});
        return 1;
    }
    const frames = sbc.len / 128;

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
    const name_len = nameLength(name);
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
    std.debug.print("a30: sending \"{s}\" ({d:.1} s); keep the case open and next to the Mac.\n", .{ name[0..name_len], @as(f64, @floatFromInt(frames)) * 128.0 / 16000.0 });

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
            \\a30 FILE [NAME]  put a sound (up to 60 s) on the earbuds
            \\Keep the earbuds in the open case, plugged in, next to the Mac.
            \\
        , .{});
        return 0;
    }
    if (args.len > 3) {
        std.debug.print("a30: too many words. Put a name with spaces in quotes: a30 FILE \"My Sound\"\n", .{});
        return 2;
    }
    return runUpload(alloc, init.io, cmd, if (args.len > 2) args[2] else null);
}

test {
    _ = packet;
    _ = sbc_enc;
}

test "crc32 check value" {
    try std.testing.expectEqual(@as(u32, 0xCBF4_3926), crc32("123456789"));
}

test "crc16 check value" {
    // CRC-16/XMODEM check value.
    try std.testing.expectEqual(@as(u16, 0x31C3), crc16("123456789"));
}

test "pcmSamples finds data past extra chunks and checks the format" {
    const fmt = "fmt " ++ "\x10\x00\x00\x00" ++ "\x01\x00\x01\x00" ++ "\x80\x3e\x00\x00" ++ "\x00\x7d\x00\x00" ++ "\x02\x00\x10\x00";
    const wav = "RIFF\x00\x00\x00\x00WAVE" ++ fmt ++ "FLLR\x03\x00\x00\x00abc\x00" ++ "data\x04\x00\x00\x00\x01\x02\x03\x04";
    try std.testing.expectEqualSlices(u8, "\x01\x02\x03\x04", pcmSamples(wav).?);
    try std.testing.expectEqual(null, pcmSamples("RIFF\x00\x00\x00\x00WAVE" ++ "data\x02\x00\x00\x00\x01\x02"));
}

fn feed(ctx: *SendCtx, kind: c_int, bytes: []const u8) void {
    onSessionData(kind, bytes.ptr, @intCast(bytes.len), ctx);
}

test "a framed reply ends its wait; truncated or unrelated ones don't" {
    var ctx: SendCtx = .{};
    var want: Want = .{ .ctx = &ctx, .op = replyTo(0x92).?, .before = 0 };
    feed(&ctx, 1, &.{ 0x93, 1, 0, 0, 0 }); // length says 1, no payload
    feed(&ctx, 1, &.{0x93});
    feed(&ctx, 1, &.{ 0x83, 0, 0, 0, 0 });
    try std.testing.expectEqual(0, replied(&want));
    feed(&ctx, 1, &.{ 0x93, 1, 0, 0, 0, 1 });
    try std.testing.expectEqual(1, replied(&want));
    try std.testing.expect(!ctx.refused);
    try std.testing.expectEqual(null, replyTo(0x85));
    try std.testing.expectEqual(0x84, replyTo(0x88).?);
}

test "a refusal is latched, even if a success follows" {
    var ctx: SendCtx = .{};
    var want: Want = .{ .ctx = &ctx, .op = 0x83, .before = 0 };
    feed(&ctx, 1, &.{ 0x84, 1, 0, 0, 0, 7 });
    feed(&ctx, 1, &.{ 0x84, 1, 0, 0, 0, 1 });
    try std.testing.expect(ctx.refused);
    try std.testing.expectEqual(1, replied(&want));
}

test "the control preamble waits for the reply naming its command" {
    var ctx: SendCtx = .{};
    var want: CtrlWant = .{ .ctx = &ctx, .before = 0, .cmd = .{ 0x05, 0x05 } };
    feed(&ctx, 0, &.{ 0x09, 0xFF, 0x00, 0x00, 0x01, 0x01, 0x01, 0x0A, 0x00 });
    feed(&ctx, 0, &.{ 0x08, 0xEE, 0x00, 0x00, 0x00, 0x05, 0x05, 0x0A, 0x00 });
    try std.testing.expectEqual(0, ctrlReplied(&want));
    feed(&ctx, 0, &.{ 0x09, 0xFF, 0x00, 0x00, 0x01, 0x05, 0x05, 0x0A, 0x00 });
    try std.testing.expectEqual(1, ctrlReplied(&want));
}
