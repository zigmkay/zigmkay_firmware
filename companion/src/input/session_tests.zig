//! The Linux session keymap of the native bridge, fed with keymap text the
//! way a Wayland compositor sends it. No Wayland or X11 connection is opened;
//! the keymaps compile from the system's XKB data, not the active layout.
const std = @import("std");
const testing = std.testing;
const root = @import("root.zig");
const ScanCode = root.ScanCode;
const Session = root.LinuxSession;

const RuleNames = extern struct {
    rules: ?[*:0]const u8 = null,
    model: ?[*:0]const u8 = null,
    layout: ?[*:0]const u8 = null,
    variant: ?[*:0]const u8 = null,
    options: ?[*:0]const u8 = null,
};
extern fn xkb_context_new(flags: c_int) ?*anyopaque;
extern fn xkb_context_unref(*anyopaque) void;
extern fn xkb_keymap_new_from_names(*anyopaque, *const RuleNames, flags: c_int) ?*anyopaque;
extern fn xkb_keymap_get_as_string(*anyopaque, format: c_int) ?[*:0]u8;
extern fn xkb_keymap_unref(*anyopaque) void;

/// A session with the keymap of `layout` and `variant`, as keymap text.
fn open(layout: [*:0]const u8, variant: [*:0]const u8, group: u32) !*Session {
    const context = xkb_context_new(0) orelse return error.NoXkbContext;
    defer xkb_context_unref(context);
    const keymap = xkb_keymap_new_from_names(context, &.{ .rules = "evdev", .model = "pc105", .layout = layout, .variant = variant }, 0) orelse return error.NoXkbKeymap;
    defer xkb_keymap_unref(keymap);
    const text = xkb_keymap_get_as_string(keymap, 1) orelse return error.NoXkbKeymapText;
    defer std.c.free(text);
    return Session.fromKeymap(std.mem.span(text), group) orelse error.KeymapRejected;
}

fn expectKey(session: *Session, expected: u21, usage: ScanCode, shift: bool, level3: bool) !void {
    try testing.expectEqual(@as(u32, expected), session.key(@intCast(@backingInt(usage)), shift, level3));
}

test "German session keymap shows dead keys as their accents" {
    const de = try open("de", "", 0);
    defer de.deinit();
    try expectKey(de, '^', .KC_GRAVE, false, false);
    try expectKey(de, '°', .KC_GRAVE, true, false);
    try expectKey(de, '´', .KC_EQUAL, false, false);
    try expectKey(de, '`', .KC_EQUAL, true, false);
    try expectKey(de, 'ß', .KC_MINUS, false, false);
    try expectKey(de, 'z', .KC_Y, false, false);
    try expectKey(de, 'Z', .KC_Y, true, false);
    try testing.expect(de.altgr());
    try expectKey(de, '@', .KC_Q, false, true);
    try expectKey(de, '€', .KC_E, false, true);
}

test "session keymap follows the active layout group" {
    const us_de = try open("us,de", "altgr-intl,", 0);
    defer us_de.deinit();
    try expectKey(us_de, '`', .KC_GRAVE, false, false);
    try expectKey(us_de, 'y', .KC_Y, false, false);
    try testing.expect(us_de.altgr());
    try expectKey(us_de, 'ä', .KC_Q, false, true);
    try expectKey(us_de, 'Ä', .KC_Q, true, true);

    const de = try open("us,de", "altgr-intl,", 1);
    defer de.deinit();
    try expectKey(de, '^', .KC_GRAVE, false, false);
    try expectKey(de, 'z', .KC_Y, false, false);
    try expectKey(de, '@', .KC_Q, false, true);
}

test "session keymap without AltGr types no third level" {
    const us = try open("us", "", 0);
    defer us.deinit();
    try testing.expect(!us.altgr());
    try expectKey(us, 'q', .KC_Q, false, true);
    try expectKey(us, '`', .KC_GRAVE, false, false);
    try expectKey(us, '~', .KC_GRAVE, true, false);
    // Keys without a character type nothing.
    try expectKey(us, 0, .KC_KP_1, false, false); // KP_End without NumLock
}

test "session keymap rejects invalid keymap text" {
    try testing.expectEqual(@as(?*Session, null), Session.fromKeymap("not a keymap", 0));
}
