//! Companion release versions: `MAJOR.MINOR.PATCH` (stable) or
//! `MAJOR.MINOR.PATCH-preview.N` (prerelease), in canonical decimal form.
const std = @import("std");

pub const Channel = enum { stable, preview };

/// The channel of the canonical release version `text`.
pub fn channel(text: []const u8) !Channel {
    const marker = std.mem.indexOf(u8, text, "-preview.");
    var numbers = std.mem.splitScalar(u8, text[0 .. marker orelse text.len], '.');
    for (0..3) |_| try decimal(numbers.next() orelse return error.InvalidPreviewTag);
    if (numbers.next() != null) return error.InvalidPreviewTag;
    const start = marker orelse return .stable;
    try decimal(text[start + "-preview.".len ..]);
    return .preview;
}

fn decimal(value: []const u8) !void {
    if (value.len == 0 or (value.len > 1 and value[0] == '0')) return error.InvalidPreviewTag;
    for (value) |c| if (!std.ascii.isDigit(c)) return error.InvalidPreviewTag;
    _ = std.fmt.parseInt(u32, value, 10) catch return error.InvalidPreviewTag;
}

test "release versions are canonical stable or preview versions" {
    try std.testing.expectEqual(Channel.stable, try channel("0.3.1"));
    try std.testing.expectEqual(Channel.stable, try channel("10.0.20"));
    try std.testing.expectEqual(Channel.preview, try channel("0.4.0-preview.1"));
    for ([_][]const u8{
        "",
        "0.1",
        "0.1.0.1",
        "00.1.0",
        "0.1.0-alpha.1",
        "0.1-preview.1",
        "0.1.0-preview.01",
        "0.1.0-preview.",
        "0.1.0-preview.1-extra",
        "0.1.0-preview.1.2",
        "0.1.0\"",
        "4294967296.0.0",
    }) |text| try std.testing.expectError(error.InvalidPreviewTag, channel(text));
}
