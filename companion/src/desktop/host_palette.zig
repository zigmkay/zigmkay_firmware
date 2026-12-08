//! Explicit owned OS-label preview capture; rendering never queries an input source.
const std = @import("std");
const labels = @import("labels.zig");
const zkeymap = @import("zkeymap");
const Modifiers = @import("layout-model").Modifiers;

/// The modifiers of a key on `host` with Shift and the third level, the level
/// Option types on macOS and AltGr (Right Alt) on Windows and Linux. Left Alt
/// types no characters on Windows and Linux.
pub fn levelModifiers(host: labels.Host, shift: bool, third_level: bool) Modifiers {
    return .{
        .left_shift = shift,
        .left_alt = third_level and host == .macos,
        .right_alt = third_level and host != .macos,
    };
}

/// The toggle caption of the third level on `host`.
pub fn thirdLevelName(host: labels.Host) []const u8 {
    return if (host == .macos) option_name else "AltGr";
}

const option_name = labels.keycap_symbols.Symbol.literal(.option) ++ " Option";

pub const Cache = struct {
    arena: std.heap.ArenaAllocator,
    captions: [4][256][]const u8,
    source_id: []const u8,
    revision: u64,
    host: labels.Host,

    pub fn init(
        gpa: std.mem.Allocator,
        host: labels.Host,
        source_id: []const u8,
        revision: u64,
        translator: anytype,
    ) !Cache {
        if (source_id.len > 4096 or !std.unicode.utf8ValidateSlice(source_id)) return error.InvalidInputSourceIdentity;
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        const owned_id = try a.dupe(u8, source_id);
        var captions: [4][256][]const u8 = undefined;
        for (&captions, 0..) |*variant, mods| for (variant, 0..) |*entry, code| {
            var scratch: [256]u8 = undefined;
            var text = labels.keycapUsage(host, @intCast(code), &scratch);
            if (zkeymap.isLayoutDependent(@intCast(code)) and code != 44) {
                const result = translator.keyToText(.{
                    .tap_keycode = @intCast(code),
                    .tap_modifiers = levelModifiers(host, mods & 1 != 0, mods & 2 != 0),
                });
                if (result.len > result.data.len) return error.InvalidPaletteTranslation;
                if (result.len != 0) {
                    text = result.data[0..result.len];
                    if (!std.unicode.utf8ValidateSlice(text)) return error.InvalidPaletteTranslation;
                    entry.* = try a.dupe(u8, text);
                    continue;
                }
                // Without a character on the third level (AltGr on Windows),
                // the US caption would name a character the key does not type.
                if (mods & 2 != 0) {
                    entry.* = "";
                    continue;
                }
            }
            entry.* = try a.dupe(u8, text);
        };
        // Right Alt is AltGr where it types a third level: Windows types none
        // with it on a US layout, and Linux makes it level 3 only in keymaps
        // with AltGr.
        if (host != .macos and hasThirdLevel(&captions)) {
            for (&captions) |*variant| variant[230] = "AltGr";
        }
        return .{
            .arena = arena,
            .captions = captions,
            .source_id = owned_id,
            .revision = revision,
            .host = host,
        };
    }

    fn hasThirdLevel(captions: *const [4][256][]const u8) bool {
        for (0..256) |code| {
            if (!zkeymap.isLayoutDependent(@intCast(code)) or code == 44) continue;
            const third = captions[2][code];
            if (third.len != 0 and !std.mem.eql(u8, third, captions[0][code])) return true;
        }
        return false;
    }

    pub fn deinit(self: *Cache) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn caption(self: *const Cache, code: u8, shift: bool, option: bool) []const u8 {
        return self.captions[@as(usize, @intFromBool(shift)) | (@as(usize, @intFromBool(option)) << 1)][code];
    }

    /// The captured text of `input`, so labels can use the cache as their
    /// layout. Only the levels the cache holds translate: other modifiers,
    /// and keys that do not follow the layout, type nothing here.
    pub fn keyToText(self: *const Cache, input: zkeymap.KeyCodeFire) zkeymap.TextResult {
        var result: zkeymap.TextResult = .{};
        const code = input.tap_keycode;
        if (!zkeymap.isLayoutDependent(code) or code == 44) return result;
        var rest = input.tap_modifiers;
        const shift = rest.left_shift or rest.right_shift;
        rest.left_shift = false;
        rest.right_shift = false;
        const level = levelModifiers(self.host, false, true);
        const third = (level.left_alt and rest.left_alt) or (level.right_alt and rest.right_alt);
        if (third) {
            rest.left_alt = false;
            rest.right_alt = false;
        }
        if (rest.toByte() != 0) return result;
        const text = self.caption(@intCast(code), shift, third);
        if (text.len == 0 or text.len > result.data.len) return result;
        @memcpy(result.data[0..text.len], text);
        result.len = @intCast(text.len);
        return result;
    }

    /// The modifiers a chord picked with these toggles carries on the host.
    pub fn modifiers(self: *const Cache, shift: bool, third_level: bool) Modifiers {
        return levelModifiers(self.host, shift, third_level);
    }
};

test "the third level is Option on macOS and AltGr on Windows and Linux" {
    const t = std.testing;
    try t.expectEqual(Modifiers{ .left_alt = true }, levelModifiers(.macos, false, true));
    try t.expectEqual(Modifiers{ .right_alt = true }, levelModifiers(.windows, false, true));
    try t.expectEqual(Modifiers{ .left_shift = true, .right_alt = true }, levelModifiers(.linux, true, true));
    try t.expectEqual(Modifiers{ .left_shift = true }, levelModifiers(.windows, true, false));
    try t.expectEqualStrings("AltGr", thirdLevelName(.windows));
    try t.expectEqualStrings("AltGr", thirdLevelName(.linux));
    try t.expect(std.mem.indexOf(u8, thirdLevelName(.macos), "Option") != null);
}

test "AltGr captions and chords on a German Windows layout" {
    const t = std.testing;
    // German: AltGr+Q types @. Left Alt types nothing.
    const German = struct {
        pub fn keyToText(_: *@This(), input: zkeymap.KeyCodeFire) zkeymap.TextResult {
            if (input.tap_keycode != 20) return .{};
            const mods = input.tap_modifiers;
            const text: u8 = if (mods.right_alt) '@' else if (mods.left_alt) return .{} else if (mods.left_shift) 'Q' else 'q';
            return .{ .data = .{ text, 0, 0, 0 }, .len = 1 };
        }
    };
    var translator: German = .{};
    var cache = try Cache.init(t.allocator, .windows, "German", 1, &translator);
    defer cache.deinit();
    try t.expectEqualStrings("@", cache.caption(20, false, true));
    try t.expectEqualStrings("Q", cache.caption(20, true, false));
    try t.expectEqualStrings("AltGr", cache.caption(230, false, false));
    try t.expectEqualStrings("AltGr", cache.caption(230, true, true));
    try t.expectEqual(Modifiers{ .right_alt = true }, cache.modifiers(false, true));
    // A key with no AltGr character stays blank instead of showing its US caption.
    try t.expectEqualStrings("", cache.caption(29, false, true));
    try t.expectEqualStrings("", cache.caption(51, true, true));
    // Keys the layout does not translate keep their labels on every level.
    try t.expectEqualStrings(cache.caption(58, false, false), cache.caption(58, false, true));
}

test "Right Alt is plain Alt on layouts without a third level" {
    const t = std.testing;
    // US on Windows: Right Alt types nothing. US on Linux: the session keymap
    // has no AltGr, so the third level types the base characters.
    const Us = struct {
        windows: bool,
        pub fn keyToText(self: *@This(), input: zkeymap.KeyCodeFire) zkeymap.TextResult {
            if (input.tap_keycode != 20) return .{};
            if (input.tap_modifiers.right_alt and self.windows) return .{};
            return .{ .data = .{ if (input.tap_modifiers.left_shift) 'Q' else 'q', 0, 0, 0 }, .len = 1 };
        }
    };
    for ([_]labels.Host{ .windows, .linux }) |host| {
        var translator: Us = .{ .windows = host == .windows };
        var cache = try Cache.init(t.allocator, host, "US", 1, &translator);
        defer cache.deinit();
        try t.expectEqualStrings("Alt", cache.caption(230, false, false));
        try t.expectEqualStrings("Alt", cache.caption(226, false, false));
        try t.expectEqualStrings("Ctrl", cache.caption(228, false, false));
    }
}

test "the OS keyboard has the ISO key and translates it" {
    const t = std.testing;
    var found = false;
    for (rows(.macos)) |row| for (row) |key| {
        if (key.code == 100) found = true;
    };
    try t.expect(found);
    // German Mac: the ISO key types § and Shift ±.
    const Mac = struct {
        pub fn keyToText(_: *@This(), input: zkeymap.KeyCodeFire) zkeymap.TextResult {
            if (input.tap_keycode != 100) return .{};
            return if (input.tap_modifiers.left_shift) .{ .data = .{ 0xC2, 0xB1, 0, 0 }, .len = 2 } else .{ .data = .{ 0xC2, 0xA7, 0, 0 }, .len = 2 };
        }
    };
    var translator: Mac = .{};
    var cache = try Cache.init(t.allocator, .macos, "German", 1, &translator);
    defer cache.deinit();
    try t.expectEqualStrings("§", cache.caption(100, false, false));
    try t.expectEqualStrings("±", cache.caption(100, true, false));
}

pub const HostKey = struct { code: u8, name: []const u8 = "", units: f32 = 1 };

const upper_rows = [_][]const HostKey{
    &.{
        .{ .code = 41 },
        .{ .code = 58 },
        .{ .code = 59 },
        .{ .code = 60 },
        .{ .code = 61 },
        .{ .code = 62 },
        .{ .code = 63 },
        .{ .code = 64 },
        .{ .code = 65 },
        .{ .code = 66 },
        .{ .code = 67 },
        .{ .code = 68 },
        .{ .code = 69 },
        .{ .code = 76, .name = "Del" },
    },
    &.{
        .{ .code = 53 },
        .{ .code = 30 },
        .{ .code = 31 },
        .{ .code = 32 },
        .{ .code = 33 },
        .{ .code = 34 },
        .{ .code = 35 },
        .{ .code = 36 },
        .{ .code = 37 },
        .{ .code = 38 },
        .{ .code = 39 },
        .{ .code = 45 },
        .{ .code = 46 },
        .{ .code = 42, .units = 2 },
    },
    &.{
        .{ .code = 43, .units = 1.5 },
        .{ .code = 20 },
        .{ .code = 26 },
        .{ .code = 8 },
        .{ .code = 21 },
        .{ .code = 23 },
        .{ .code = 28 },
        .{ .code = 24 },
        .{ .code = 12 },
        .{ .code = 18 },
        .{ .code = 19 },
        .{ .code = 47 },
        .{ .code = 48 },
        .{ .code = 49, .units = 1.5 },
    },
    &.{
        .{ .code = 57, .units = 1.75 },
        .{ .code = 4 },
        .{ .code = 22 },
        .{ .code = 7 },
        .{ .code = 9 },
        .{ .code = 10 },
        .{ .code = 11 },
        .{ .code = 13 },
        .{ .code = 14 },
        .{ .code = 15 },
        .{ .code = 51 },
        .{ .code = 52 },
        .{ .code = 40, .units = 2.25 },
    },
    &.{
        .{ .code = 225, .name = "Shift", .units = 1.25 },
        // The ISO key: < > | on PC layouts, § ± on Mac layouts.
        .{ .code = 100 },
        .{ .code = 29 },
        .{ .code = 27 },
        .{ .code = 6 },
        .{ .code = 25 },
        .{ .code = 5 },
        .{ .code = 17 },
        .{ .code = 16 },
        .{ .code = 54 },
        .{ .code = 55 },
        .{ .code = 56 },
        .{ .code = 229, .name = "Shift", .units = 1.75 },
        .{ .code = 82 },
    },
};

/// The bottom row of a Mac keyboard: no right Control.
const mac_bottom = [_]HostKey{
    .{ .code = 224, .name = "Control", .units = 1.25 },
    .{ .code = 226, .name = "Option", .units = 1.25 },
    .{ .code = 227, .name = "Command", .units = 1.5 },
    .{ .code = 44, .units = 5.5 },
    .{ .code = 231, .name = "Command", .units = 1.5 },
    .{ .code = 230, .name = "Option" },
    .{ .code = 80 },
    .{ .code = 81 },
    .{ .code = 79 },
};

/// The bottom row of a PC keyboard on Windows and Linux. Right Alt is AltGr
/// on layouts with a third level.
const pc_bottom = [_]HostKey{
    .{ .code = 224, .name = "Ctrl", .units = 1.25 },
    .{ .code = 227, .name = "Win", .units = 1.25 },
    .{ .code = 226, .name = "Alt", .units = 1.25 },
    .{ .code = 44, .units = 5.75 },
    .{ .code = 230, .name = "AltGr", .units = 1.25 },
    .{ .code = 228, .name = "Ctrl", .units = 1.25 },
    .{ .code = 80 },
    .{ .code = 81 },
    .{ .code = 79 },
};

const mac_rows = upper_rows ++ [_][]const HostKey{&mac_bottom};
const pc_rows = upper_rows ++ [_][]const HostKey{&pc_bottom};

/// The OS keyboard of `host`, row by row.
pub fn rows(host: labels.Host) []const []const HostKey {
    return if (host == .macos) &mac_rows else &pc_rows;
}

test "the bottom row follows the host's keyboard" {
    const t = std.testing;
    const codes = struct {
        fn of(host: labels.Host) [9]u8 {
            const bottom = rows(host)[rows(host).len - 1];
            var out: [9]u8 = undefined;
            for (bottom, &out) |key, *code| code.* = key.code;
            return out;
        }
    };
    // Control, Option, Command, space, Command, Option on a Mac.
    try t.expectEqual([9]u8{ 224, 226, 227, 44, 231, 230, 80, 81, 79 }, codes.of(.macos));
    // Ctrl, Win, Alt, space, AltGr, Ctrl on Windows and Linux.
    for ([_]labels.Host{ .windows, .linux }) |host|
        try t.expectEqual([9]u8{ 224, 227, 226, 44, 230, 228, 80, 81, 79 }, codes.of(host));
    // Every host's keyboard is as wide as its widest upper row.
    var widest: f32 = 0;
    for (upper_rows) |row| {
        var units: f32 = 0;
        for (row) |key| units += key.units;
        widest = @max(widest, units);
    }
    for ([_][]const HostKey{ &mac_bottom, &pc_bottom }) |row| {
        var units: f32 = 0;
        for (row) |key| units += key.units;
        try t.expectApproxEqAbs(widest, units, 0.001);
    }
}

test "popup labels name a key by what the captured layout types" {
    const t = std.testing;
    // A Danish layout types æ and Æ on the US semicolon key (usage 0x33).
    const Danish = struct {
        pub fn keyToText(_: *@This(), input: zkeymap.KeyCodeFire) zkeymap.TextResult {
            var result: zkeymap.TextResult = .{};
            if (input.tap_keycode != 0x33 or input.tap_modifiers.right_alt) return result;
            const text = if (input.tap_modifiers.left_shift) "Æ" else "æ";
            @memcpy(result.data[0..text.len], text);
            result.len = text.len;
            return result;
        }
    };
    var translator: Danish = .{};
    var cache = try Cache.init(t.allocator, .linux, "fixture", 1, &translator);
    defer cache.deinit();
    try t.expectEqualStrings("æ", (&cache.keyToText(.{ .tap_keycode = 0x33 })).slice());
    try t.expectEqualStrings("Æ", (&cache.keyToText(.{ .tap_keycode = 0x33, .tap_modifiers = .{ .left_shift = true } })).slice());
    // Ctrl is not a level the cache holds, and Enter does not follow the layout.
    try t.expectEqual(@as(u8, 0), cache.keyToText(.{ .tap_keycode = 0x33, .tap_modifiers = .{ .left_ctrl = true } }).len);
    try t.expectEqual(@as(u8, 0), cache.keyToText(.{ .tap_keycode = 0x28 }).len);

    var buffer: [256]u8 = undefined;
    try t.expectEqualStrings("æ", labels.tapWithLayout(&cache, .{ .key_press = .{ .tap_keycode = 0x33 } }, &buffer));
    try t.expectEqualStrings(";", labels.tap(.{ .key_press = .{ .tap_keycode = 0x33 } }, &buffer));
}
