const std = @import("std");

// Soundcore packet framing, from captures (docs/transfer.md):
// 5-byte direction, command (2), total length
// (u16 LE, includes checksum), body, checksum (low byte of the sum
// of all preceding bytes).

const outbound_header = [_]u8{ 0x08, 0xee, 0x00, 0x00, 0x00 };

pub fn checksum(bytes: []const u8) u8 {
    var sum: u8 = 0;
    for (bytes) |b| sum +%= b;
    return sum;
}

/// Frame an outbound packet. Caller owns the returned slice.
pub fn frameOutbound(allocator: std.mem.Allocator, command: [2]u8, body: []const u8) ![]u8 {
    const total = 5 + 2 + 2 + body.len + 1;
    const out = try allocator.alloc(u8, total);
    @memcpy(out[0..5], &outbound_header);
    out[5] = command[0];
    out[6] = command[1];
    std.mem.writeInt(u16, out[7..9], @intCast(total), .little);
    @memcpy(out[9 .. 9 + body.len], body);
    out[total - 1] = checksum(out[0 .. total - 1]);
    return out;
}

fn expectEqual(expected: []const u8, actual: []const u8) !void {
    try std.testing.expectEqualSlices(u8, expected, actual);
}

test checksum {
    try std.testing.expectEqual(@as(u8, 0), checksum(&.{}));
    try std.testing.expectEqual(@as(u8, 3), checksum(&.{ 1, 2 }));
    // Wraps past 255: 0xff + 0x02 = 0x01.
    try std.testing.expectEqual(@as(u8, 1), checksum(&.{ 0xff, 0x02 }));
}

test "frame request-state matches hand-computed bytes" {
    const alloc = std.testing.allocator;
    const framed = try frameOutbound(alloc, .{ 0x01, 0x01 }, &.{});
    defer alloc.free(framed);
    // Sum before checksum: 08+ee+01+01+0a = 0x102, low byte 0x02.
    try expectEqual(&.{ 0x08, 0xee, 0x00, 0x00, 0x00, 0x01, 0x01, 0x0a, 0x00, 0x02 }, framed);
}

test "frame set-local matches hand-computed bytes" {
    const alloc = std.testing.allocator;
    const framed = try frameOutbound(alloc, .{ 0x01, 0xa9 }, &.{0x01});
    defer alloc.free(framed);
    // Sum before checksum: 08+ee+01+a9+0b+01 = 0x1ac, low byte 0xac.
    try expectEqual(framed, &.{ 0x08, 0xee, 0x00, 0x00, 0x00, 0x01, 0xa9, 0x0b, 0x00, 0x01, 0xac });
}
