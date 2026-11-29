//! Spacing characters of X dead keysyms. xkbcommon has no character for a
//! dead key, so a caption shows the accent it types on its own.

/// The character a dead `keysym` stands for, or null for other keysyms.
pub fn spacing(keysym: u32) ?u21 {
    return switch (keysym) {
        0xFE50 => '`', // dead_grave
        0xFE51 => '´', // dead_acute
        0xFE52 => '^', // dead_circumflex
        0xFE53 => '~', // dead_tilde
        0xFE54 => '¯', // dead_macron
        0xFE55 => '˘', // dead_breve
        0xFE56 => '˙', // dead_abovedot
        0xFE57 => '¨', // dead_diaeresis
        0xFE58 => '˚', // dead_abovering
        0xFE59 => '˝', // dead_doubleacute
        0xFE5A => 'ˇ', // dead_caron
        0xFE5B => '¸', // dead_cedilla
        0xFE5C => '˛', // dead_ogonek
        0xFE5D => 'ͺ', // dead_iota
        0xFE5E => '゛', // dead_voiced_sound
        0xFE5F => '゜', // dead_semivoiced_sound
        else => null,
    };
}

test "dead keysyms stand for their spacing accents" {
    const testing = @import("std").testing;
    try testing.expectEqual(@as(?u21, '^'), spacing(0xFE52));
    try testing.expectEqual(@as(?u21, '´'), spacing(0xFE51));
    try testing.expectEqual(@as(?u21, '`'), spacing(0xFE50));
    try testing.expectEqual(@as(?u21, '~'), spacing(0xFE53));
    try testing.expectEqual(@as(?u21, '¨'), spacing(0xFE57));
    try testing.expectEqual(@as(?u21, 'ˇ'), spacing(0xFE5A));
    // Ordinary and unassigned keysyms have no dead-key accent.
    try testing.expectEqual(@as(?u21, null), spacing('a'));
    try testing.expectEqual(@as(?u21, null), spacing(0x0060)); // grave
    try testing.expectEqual(@as(?u21, null), spacing(0xFE03)); // ISO_Level3_Shift
    try testing.expectEqual(@as(?u21, null), spacing(0));
}
