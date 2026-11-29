//! Presentation rules shared by the animated tutor and native acceptance checks.
const std = @import("std");
const practice = @import("practice.zig");
const Session = practice.Session;
pub const Range = struct { start: usize, end: usize };

pub fn whitespace(cp: u21) bool {
    return cp == ' ' or cp == '\n' or cp == '\t';
}

/// Keep a mistake in view until it is corrected, rather than moving past it.
pub fn focus(session: *const Session) usize {
    if (session.error_mode != .flow_backspace) {
        return @min(session.len, session.reference_len);
    }
    for (session.typed[0..@min(session.len, session.reference_len)], 0..) |cp, i| {
        if (cp != session.reference[i]) return i;
    }
    return @min(session.len, session.reference_len);
}

pub fn word(reference: []const u21, index: usize) Range {
    if (index >= reference.len) return .{ .start = reference.len, .end = reference.len };
    if (whitespace(reference[index])) return .{ .start = index, .end = index + 1 };
    var start = index;
    var end = index + 1;
    while (start > 0 and !whitespace(reference[start - 1])) start -= 1;
    while (end < reference.len and !whitespace(reference[end])) end += 1;
    return .{ .start = start, .end = end };
}

/// Word-wrap English; preserve Zig line structure, wrapping only long lines.
pub fn lines(reference: []const u21, columns: usize, buffer: []Range) []Range {
    var count: usize = 0;
    var start: usize = 0;
    while (start < reference.len and count < buffer.len) {
        var end = start;
        while (end < reference.len and reference[end] != '\n' and end - start < @max(1, columns)) end += 1;
        if (end < reference.len and reference[end] != '\n') {
            var split = end;
            while (split > start and reference[split - 1] != ' ') split -= 1;
            if (split > start) end = split;
        } else if (end < reference.len) end += 1;
        buffer[count] = .{ .start = start, .end = end };
        count += 1;
        start = end;
    }
    return buffer[0..count];
}

pub fn currentLine(ranges: []const Range, index: usize) usize {
    for (ranges, 0..) |range, i| if (index < range.end) return i;
    return ranges.len -| 1;
}

/// Computes the visible 3-line sliding window `[start_line, end_line)` centered around `active_line`.
pub fn visibleThreeLines(total_lines: usize, active_line: usize) Range {
    if (total_lines <= 3) return .{ .start = 0, .end = total_lines };
    if (active_line == 0) return .{ .start = 0, .end = 3 };
    if (active_line + 1 >= total_lines) return .{ .start = total_lines - 3, .end = total_lines };
    return .{ .start = active_line - 1, .end = active_line + 2 };
}

pub fn glyph(cp: u21, explicit_space: bool, buffer: *[4]u8) []const u8 {
    return switch (cp) {
        ' ' => if (explicit_space) "␣" else " ",
        '\n' => "↵",
        '\t' => "⇥",
        else => buffer[0 .. std.unicode.utf8Encode(cp, buffer) catch 0],
    };
}

/// Horizontal position of cell `idx` on a line starting at `start_x`.
/// When `shift_before_cursor` is true (inline wrong-key display on the active
/// line), only characters left of `focus` shift left by one `cell_w` to make
/// room for the mistyped key; the cursor and everything after it stay rigid.
pub fn cellX(start_x: f32, col: usize, cell_w: f32, shift_before_cursor: bool, idx: usize, focus_idx: usize) f32 {
    const base = start_x + @as(f32, @floatFromInt(col)) * cell_w;
    return if (shift_before_cursor and idx < focus_idx) base - cell_w else base;
}

/// Horizontal position of the inline mistyped character directly left of the
/// cursor at `focus_idx` on a line starting at `line_start`.
pub fn wrongCharX(start_x: f32, focus_idx: usize, line_start: usize, cell_w: f32) f32 {
    return start_x + @as(f32, @floatFromInt(focus_idx - line_start)) * cell_w - cell_w;
}

test "word focus follows Unicode, whitespace, mistakes and correction" {
    var s: Session = .{ .error_mode = .flow_backspace };
    try s.load("The café.\n");
    try std.testing.expectEqualDeep(
        Range{ .start = 0, .end = 3 },
        word(s.reference[0..s.reference_len], focus(&s)),
    );
    try s.insert("Thx", 0, false);
    try std.testing.expectEqual(@as(usize, 2), focus(&s));
    s.backspace();
    try s.insert("e ", 10, false);
    try std.testing.expectEqualDeep(
        Range{ .start = 4, .end = 9 },
        word(s.reference[0..s.reference_len], focus(&s)),
    );
    try s.insert("café.", 20, false);
    try std.testing.expectEqualDeep(
        Range{ .start = 9, .end = 10 },
        word(s.reference[0..s.reference_len], focus(&s)),
    );
}

test "wrapped context covers every character including indentation and newline" {
    var s: Session = .{};
    try s.load("a long word\n    return value;\n");
    var buffer: [32]Range = undefined;
    const result = lines(s.reference[0..s.reference_len], 8, &buffer);
    var next: usize = 0;
    for (result) |range| {
        try std.testing.expectEqual(next, range.start);
        try std.testing.expect(range.end > range.start);
        next = range.end;
    }
    try std.testing.expectEqual(s.reference_len, next);
    try std.testing.expectEqual(@as(usize, 1), currentLine(result, 7));
    try std.testing.expectEqualDeep(Range{ .start = 0, .end = 3 }, visibleThreeLines(6, 0));
    try std.testing.expectEqualDeep(Range{ .start = 1, .end = 4 }, visibleThreeLines(6, 2));
    try std.testing.expectEqualDeep(Range{ .start = 3, .end = 6 }, visibleThreeLines(6, 5));
}

test "inline wrong-key shift moves only the typed prefix left while keeping the cursor and rest rigid" {
    const start_x: f32 = 100.0;
    const cell_w: f32 = 18.0;
    const line_start: usize = 10;
    const focus_idx: usize = 14; // col 4 on this line

    // Typed prefix (cols 0..3) shifts left by exactly one cell.
    for (0..4) |col| {
        const idx = line_start + col;
        const normal = cellX(start_x, col, cell_w, false, idx, focus_idx);
        const shifted = cellX(start_x, col, cell_w, true, idx, focus_idx);
        try std.testing.expectEqual(normal - cell_w, shifted);
    }

    // Wrong key sits immediately left of the cursor without overlapping col 3.
    const cursor_x = cellX(start_x, 4, cell_w, true, focus_idx, focus_idx);
    const wrong_x = wrongCharX(start_x, focus_idx, line_start, cell_w);
    const prev_x = cellX(start_x, 3, cell_w, true, focus_idx - 1, focus_idx);
    try std.testing.expectEqual(cursor_x - cell_w, wrong_x);
    try std.testing.expectEqual(wrong_x - cell_w, prev_x);

    // Cursor (col 4) and everything after it (cols 5..9) stay at their exact x.
    for (4..10) |col| {
        const idx = line_start + col;
        try std.testing.expectEqual(
            cellX(start_x, col, cell_w, false, idx, focus_idx),
            cellX(start_x, col, cell_w, true, idx, focus_idx),
        );
    }

    // Other lines (shift_before_cursor == false) never move.
    for (0..10) |col| {
        try std.testing.expectEqual(
            start_x + @as(f32, @floatFromInt(col)) * cell_w,
            cellX(start_x, col, cell_w, false, col, focus_idx),
        );
    }
}
