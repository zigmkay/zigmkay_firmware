//! Where the keyboard canvas draws combo keycaps. An anchored cap sits small
//! on the gap between its trigger keys; a cap dragged away is drawn full size
//! at its stored position, in hundredths of a key unit of the board geometry.
const std = @import("std");
const p = @import("project");
const physical_view = @import("physical_view.zig");

pub const Point = struct { x: f32 = 0, y: f32 = 0 };
const Rect = physical_view.Rect;

/// Side of an anchored cap, as a share of a key.
pub const anchored_share: f32 = 0.5;
/// A cap dropped closer than this many keys to its gap anchors again.
pub const snap_keys: f32 = 0.6;

pub fn center(r: Rect) Point {
    return .{ .x = r.x + r.w / 2, .y = r.y + r.h / 2 };
}

/// The gap between two trigger keys: the middle of their centres.
pub fn gap(first: Rect, second: Rect) Point {
    const a = center(first);
    const b = center(second);
    return .{ .x = (a.x + b.x) / 2, .y = (a.y + b.y) / 2 };
}

/// A stored cap position on the canvas.
pub fn toCanvas(cap: p.ComboCap, fitted: physical_view.Fit) Point {
    return .{
        .x = fitted.offset_x + @as(f32, @floatFromInt(cap.x)) / 100 * fitted.scale,
        .y = fitted.offset_y + @as(f32, @floatFromInt(cap.y)) / 100 * fitted.scale,
    };
}

/// A canvas point as a stored cap position, kept within reach.
pub fn fromCanvas(point: Point, fitted: physical_view.Fit) p.ComboCap {
    const limit: f32 = p.ComboCap.reach * 100;
    const x = std.math.clamp((point.x - fitted.offset_x) / fitted.scale * 100, -limit, limit);
    const y = std.math.clamp((point.y - fitted.offset_y) / fitted.scale * 100, -limit, limit);
    return .{ .x = @intFromFloat(@round(x)), .y = @intFromFloat(@round(y)) };
}

/// The cap a drop at `point` stores: null near the gap, which anchors it.
pub fn drop(point: Point, anchor: Point, fitted: physical_view.Fit) ?p.ComboCap {
    const dx = point.x - anchor.x;
    const dy = point.y - anchor.y;
    if (@sqrt(dx * dx + dy * dy) < snap_keys * fitted.scale) return null;
    return fromCanvas(point, fitted);
}

/// A square cap of `side` around `point`.
pub fn square(point: Point, side: f32) Rect {
    return .{ .x = point.x - side / 2, .y = point.y - side / 2, .w = side, .h = side };
}

test "caps anchor on the gap, store dragged positions and snap back near the gap" {
    const t = std.testing;
    const fitted: physical_view.Fit = .{ .scale = 50, .offset_x = 20, .offset_y = 10 };
    const first: Rect = .{ .x = 20, .y = 10, .w = 50, .h = 50 };
    const second: Rect = .{ .x = 70, .y = 10, .w = 50, .h = 50 };
    const anchor = gap(first, second);
    try t.expectEqual(Point{ .x = 70, .y = 35 }, anchor);
    // Near the gap the cap anchors again.
    try t.expectEqual(@as(?p.ComboCap, null), drop(.{ .x = 80, .y = 50 }, anchor, fitted));
    // Further out it keeps its place, in hundredths of a key.
    const stored = drop(.{ .x = 95, .y = 135 }, anchor, fitted).?;
    try t.expectEqual(p.ComboCap{ .x = 150, .y = 250 }, stored);
    const back = toCanvas(stored, fitted);
    try t.expectApproxEqAbs(@as(f32, 95), back.x, 0.001);
    try t.expectApproxEqAbs(@as(f32, 135), back.y, 0.001);
    // Far drops stay within the reach validation accepts.
    const far = fromCanvas(.{ .x = 1e9, .y = -1e9 }, fitted);
    try t.expectEqual(p.ComboCap{ .x = p.ComboCap.reach * 100, .y = -p.ComboCap.reach * 100 }, far);
    try t.expectEqual(Rect{ .x = 60, .y = 25, .w = 20, .h = 20 }, square(anchor, 20));
}
