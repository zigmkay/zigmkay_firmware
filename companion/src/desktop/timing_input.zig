//! What the text of a timing field means. Digits make a plain number, a
//! variable's name binds the field to it, and any other valid name offers to
//! create a variable.
const std = @import("std");
const p = @import("project");

pub const Parsed = union(enum) {
    empty,
    /// A plain number in milliseconds within the accepted range.
    number: u16,
    /// Digits outside `min` to `max_ms`.
    out_of_range,
    /// The index of the variable with exactly this name.
    variable: usize,
    /// A valid name no variable has yet.
    new_name: []const u8,
    invalid,
};

/// `min` is the smallest number the field takes: 0 for an autofire start
/// delay, which may fire at once, and 1 for every other timing.
pub fn parse(text: []const u8, variables: []const p.Variable, min: u16) Parsed {
    const trimmed = std.mem.trim(u8, text, " \t");
    if (trimmed.len == 0) return .empty;
    if (allDigits(trimmed)) {
        const value = std.fmt.parseInt(u32, trimmed, 10) catch return .out_of_range;
        if (value < min or value > p.variables.max_ms) return .out_of_range;
        return .{ .number = @intCast(value) };
    }
    for (variables, 0..) |variable, index| if (std.mem.eql(u8, variable.name, trimmed)) return .{ .variable = index };
    if (p.variables.nameValid(trimmed)) return .{ .new_name = trimmed };
    return .invalid;
}

/// True once the text holds a letter, so the field suggests variables.
pub fn wantsSuggestions(text: []const u8) bool {
    for (text) |byte| if (std.ascii.isAlphabetic(byte) or byte == '_') return true;
    return false;
}

fn allDigits(text: []const u8) bool {
    for (text) |byte| if (!std.ascii.isDigit(byte)) return false;
    return true;
}

/// Indexes of the variables whose name contains `text`, ignoring case, names
/// that start with it first. An empty text matches every variable.
pub fn matches(text: []const u8, variables: []const p.Variable, out: []usize) []const usize {
    const query = std.mem.trim(u8, text, " \t");
    var len: usize = 0;
    for ([_]bool{ true, false }) |prefix| for (variables, 0..) |variable, index| {
        if (len == out.len) break;
        const at = std.ascii.findIgnoreCase(variable.name, query) orelse continue;
        if ((at == 0) != prefix) continue;
        out[len] = index;
        len += 1;
    };
    return out[0..len];
}

/// A variable to create from a field, bound to it once created.
pub const NewVariable = struct {
    name: [p.Limits.variable_name_bytes + 1]u8 = @splat(0),
    ms: u16,

    pub fn init(name: []const u8, ms: u16) NewVariable {
        var result: NewVariable = .{ .ms = ms };
        const count = @min(name.len, p.Limits.variable_name_bytes);
        @memcpy(result.name[0..count], name[0..count]);
        return result;
    }

    pub fn nameSlice(self: *const NewVariable) []const u8 {
        return std.mem.sliceTo(&self.name, 0);
    }
};

const testing = std.testing;
const fixture = [_]p.Variable{
    .{ .id = 1, .name = "tapping_term", .ms = 200 },
    .{ .id = 2, .name = "fast_hold", .ms = 120 },
    .{ .id = 3, .name = "fast_repeat", .ms = 30 },
};

test "digits are numbers, known names bind and other names offer a new variable" {
    try testing.expectEqual(Parsed{ .number = 180 }, parse("180", &fixture, 1));
    try testing.expectEqual(Parsed{ .number = 180 }, parse(" 180 ", &fixture, 1));
    try testing.expectEqual(Parsed.out_of_range, parse("0", &fixture, 1));
    try testing.expectEqual(Parsed.out_of_range, parse("10001", &fixture, 1));
    try testing.expectEqual(Parsed.out_of_range, parse("99999999999", &fixture, 1));
    try testing.expectEqual(Parsed{ .variable = 1 }, parse("fast_hold", &fixture, 1));
    try testing.expectEqualStrings("gaming_term", parse("gaming_term", &fixture, 1).new_name);
    try testing.expectEqual(Parsed.invalid, parse("fast hold", &fixture, 1));
    try testing.expectEqual(Parsed.invalid, parse("12ms", &fixture, 1));
    try testing.expectEqual(Parsed.empty, parse("  ", &fixture, 1));
    try testing.expectEqual(Parsed{ .number = 0 }, parse("0", &fixture, 0));
    try testing.expect(wantsSuggestions("fa"));
    try testing.expect(!wantsSuggestions("120"));
}

test "suggestions list prefix matches before other matches" {
    var out: [8]usize = undefined;
    try testing.expectEqualSlices(usize, &.{ 1, 2 }, matches("fa", &fixture, &out));
    try testing.expectEqualSlices(usize, &.{ 0, 1, 2 }, matches("", &fixture, &out));
    try testing.expectEqualSlices(usize, &.{ 0, 1, 2 }, matches("T", &fixture, &out));
    try testing.expectEqualSlices(usize, &.{ 0, 2 }, matches("r", &fixture, &out));
    try testing.expectEqualSlices(usize, &.{1}, matches("hold", &fixture, &out));
    const created = NewVariable.init("gaming_term", 250);
    try testing.expectEqualStrings("gaming_term", created.nameSlice());
}
