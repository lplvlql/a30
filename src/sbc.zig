//! SBC encoder for the one profile the earbuds take: 16 kHz mono,
//! 16 blocks, 8 subbands, loudness allocation, bitpool 60, 128-byte
//! frames (docs/transfer.md). Written from the A2DP SBC specification.

const std = @import("std");

pub const frame_len = 128;
pub const samples_per_frame = 128; // 16 blocks x 8 subbands
const bitpool = 60;
const header = [3]u8{ 0x9C, 0x31, bitpool }; // sync; 16 kHz, 16 blocks, mono, loudness, 8 subbands
const offset8 = [8]i32{ -2, 0, 0, 0, 0, 0, 0, 1 }; // loudness offsets at 16 kHz

// First 41 analysis window coefficients (C0..C40, spec table); the
// window is symmetric around C40 apart from a sign flip on every other
// 16-coefficient block, and `window` rebuilds the other 39.
const half = [41]f64{
    0.00000000E+00,  1.56575398E-04,  3.43256425E-04,  5.54620202E-04,
    8.23919506E-04,  1.13992507E-03,  1.47640169E-03,  1.78371725E-03,
    2.01182542E-03,  2.10371989E-03,  1.99454554E-03,  1.61656283E-03,
    9.02154502E-04,  -1.78805361E-04, -1.64973098E-03, -3.49717454E-03,
    5.65949473E-03,  8.02941163E-03,  1.04584443E-02,  1.27472335E-02,
    1.46525263E-02,  1.59045603E-02,  1.62208471E-02,  1.53184106E-02,
    1.29371806E-02,  8.85757540E-03,  2.92408442E-03,  -4.91578024E-03,
    -1.46404076E-02, -2.61098752E-02, -3.90751381E-02, -5.31873032E-02,
    6.79989431E-02,  8.29847578E-02,  9.75753918E-02,  1.11196689E-01,
    1.23264548E-01,  1.33264415E-01,  1.40753505E-01,  1.45389847E-01,
    1.46955068E-01,
};

fn sign(i: usize) f64 {
    return if ((i / 16) % 2 == 1) -1 else 1;
}

const window: [80]f64 = blk: {
    var c: [80]f64 = undefined;
    for (0..80) |i| {
        const j = if (i <= 40) i else 80 - i;
        c[i] = half[j] * sign(j) * sign(i);
    }
    break :blk c;
};

const cosines: [8][16]f64 = blk: {
    @setEvalBranchQuota(10000);
    var m: [8][16]f64 = undefined;
    for (0..8) |k| for (0..16) |i| {
        const kf: f64 = @floatFromInt(k);
        const i_f: f64 = @floatFromInt(i);
        m[k][i] = @cos((kf + 0.5) * (i_f - 4) * std.math.pi / 8);
    };
    break :blk m;
};

pub const Encoder = struct {
    x: [80]f64 = @splat(0), // analysis history; kept across frames

    /// Encodes 128 samples into one frame.
    pub fn frame(e: *Encoder, pcm: *const [samples_per_frame]i16, out: *[frame_len]u8) void {
        var sb: [16][8]f64 = undefined;
        for (0..16) |b| e.analyze(pcm[b * 8 ..][0..8], &sb[b]);

        var scf: [8]u5 = undefined;
        for (0..8) |k| {
            var peak: f64 = 0;
            for (0..16) |b| peak = @max(peak, @abs(sb[b][k]));
            var s: u5 = 0;
            while (s < 15 and peak >= @as(f64, @floatFromInt(@as(u32, 2) << s))) s += 1;
            scf[k] = s;
        }
        const bits = allocate(scf);

        @memset(out, 0);
        @memcpy(out[0..3], &header);
        var w = BitWriter{ .buf = out, .pos = 32 };
        for (scf) |s| w.put(s, 4);
        out[3] = crc8(&.{ out[1], out[2], out[4], out[5], out[6], out[7] });
        for (0..16) |b| for (0..8) |k| {
            if (bits[k] == 0) continue;
            const levels: f64 = @floatFromInt((@as(u32, 1) << bits[k]) - 1);
            const scale: f64 = @floatFromInt(@as(u32, 2) << scf[k]);
            const q = @floor((sb[b][k] / scale + 1) * levels / 2);
            w.put(@intFromFloat(std.math.clamp(q, 0, levels)), bits[k]);
        };
    }

    fn analyze(e: *Encoder, in: *const [8]i16, s: *[8]f64) void {
        std.mem.copyBackwards(f64, e.x[8..], e.x[0..72]);
        for (0..8) |i| e.x[7 - i] = @floatFromInt(in[i]);
        var y: [16]f64 = @splat(0);
        for (0..80) |i| y[i % 16] += e.x[i] * window[i];
        for (0..8) |k| {
            var acc: f64 = 0;
            for (0..16) |i| acc += cosines[k][i] * y[i];
            s[k] = acc;
        }
    }
};

/// Loudness bit allocation (spec); always spends exactly the bitpool.
fn allocate(scf: [8]u5) [8]u5 {
    var need: [8]i32 = undefined;
    var max_need: i32 = 0;
    for (0..8) |k| {
        if (scf[k] == 0) {
            need[k] = -5;
        } else {
            const l = @as(i32, scf[k]) - offset8[k];
            need[k] = if (l > 0) @divTrunc(l, 2) else l;
        }
        max_need = @max(max_need, need[k]);
    }
    var slice = max_need + 1;
    var count: i32 = 0;
    var slices: i32 = 0;
    while (true) {
        slice -= 1;
        count += slices;
        slices = 0;
        for (need) |n| {
            if (n > slice + 1 and n < slice + 16) slices += 1 else if (n == slice + 1) slices += 2;
        }
        if (count + slices >= bitpool) break;
    }
    if (count + slices == bitpool) {
        count += slices;
        slice -= 1;
    }
    var bits: [8]i32 = undefined;
    for (0..8) |k| bits[k] = if (need[k] < slice + 2) 0 else @min(need[k] - slice, 16);
    var k: usize = 0;
    while (count < bitpool and k < 8) : (k += 1) {
        if (bits[k] >= 2 and bits[k] < 16) {
            bits[k] += 1;
            count += 1;
        } else if (need[k] == slice + 1 and bitpool > count + 1) {
            bits[k] = 2;
            count += 2;
        }
    }
    k = 0;
    while (count < bitpool and k < 8) : (k += 1) {
        if (bits[k] < 16) {
            bits[k] += 1;
            count += 1;
        }
    }
    var out: [8]u5 = undefined;
    for (0..8) |i| out[i] = @intCast(bits[i]);
    return out;
}

const BitWriter = struct {
    buf: []u8,
    pos: usize,
    fn put(w: *BitWriter, v: u32, n: u5) void {
        var i = n;
        while (i > 0) {
            i -= 1;
            if ((v >> i) & 1 == 1) w.buf[w.pos / 8] |= @as(u8, 0x80) >> @intCast(w.pos % 8);
            w.pos += 1;
        }
    }
};

/// CRC-8, polynomial x^8+x^4+x^3+x^2+1, initial 0x0F (spec).
fn crc8(data: []const u8) u8 {
    var c: u8 = 0x0F;
    for (data) |byte| {
        c ^= byte;
        for (0..8) |_| c = if (c & 0x80 != 0) (c << 1) ^ 0x1D else c << 1;
    }
    return c;
}

/// Encodes all of `pcm`, padding the last frame with silence.
pub fn encode(alloc: std.mem.Allocator, pcm: []const i16) ![]u8 {
    const n = (pcm.len + samples_per_frame - 1) / samples_per_frame;
    const out = try alloc.alloc(u8, n * frame_len);
    var e = Encoder{};
    for (0..n) |f| {
        var block: [samples_per_frame]i16 = @splat(0);
        const rest = pcm[f * samples_per_frame ..];
        const take = @min(rest.len, samples_per_frame);
        @memcpy(block[0..take], rest[0..take]);
        e.frame(&block, out[f * frame_len ..][0..frame_len]);
    }
    return out;
}

test "bit allocation spends the whole bitpool" {
    const cases = [_][8]u5{ @splat(0), @splat(15), .{ 15, 12, 9, 6, 3, 1, 0, 0 }, .{ 0, 0, 0, 0, 0, 0, 0, 1 }, .{ 5, 5, 5, 5, 5, 5, 5, 5 } };
    for (cases) |scf| {
        var sum: u32 = 0;
        for (allocate(scf)) |b| sum += b;
        try std.testing.expectEqual(@as(u32, bitpool), sum);
    }
}

test "frame header and CRC" {
    // Silence: all scale factors 0. CRC-8 over 31 3C 00 00 00 00.
    var e = Encoder{};
    var out: [frame_len]u8 = undefined;
    e.frame(&@as([samples_per_frame]i16, @splat(0)), &out);
    try std.testing.expectEqualSlices(u8, &.{ 0x9C, 0x31, 0x3C }, out[0..3]);
    try std.testing.expectEqual(crc8(&.{ 0x31, 0x3C, 0, 0, 0, 0 }), out[3]);
    try std.testing.expectEqual(@as(u8, 0x0F), crc8(&.{}));
}

test "full-scale input stays in range" {
    var pcm: [samples_per_frame * 4]i16 = undefined;
    for (&pcm, 0..) |*s, i| s.* = if (i % 2 == 0) std.math.maxInt(i16) else std.math.minInt(i16);
    const out = try encode(std.testing.allocator, &pcm);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqual(@as(usize, 4 * frame_len), out.len);
}

test "a tone lands in its subband" {
    // 1500 Hz at 16 kHz sits in subband 1 (1000-2000 Hz).
    var pcm: [samples_per_frame * 8]i16 = undefined;
    for (&pcm, 0..) |*s, i| s.* = @intFromFloat(10000 * @sin(2 * std.math.pi * 1500 * @as(f64, @floatFromInt(i)) / 16000));
    var e = Encoder{};
    var out: [frame_len]u8 = undefined;
    for (0..8) |f| e.frame(pcm[f * samples_per_frame ..][0..samples_per_frame], &out);
    const scf1 = out[4] & 0x0F;
    for (0..8) |k| {
        if (k == 1) continue;
        const s = if (k % 2 == 0) out[4 + k / 2] >> 4 else out[4 + k / 2] & 0x0F;
        try std.testing.expect(s + 3 < scf1);
    }
}
