const root = @import("../root.zig");
const hid = @import("../hid_to_platform.zig");

/// Opaque handle allocated by the C implementation in platform/linux.c.
/// Wraps xkb_context + xkb_keymap + xkb_state + cached modifier indices.
/// The bridge compiles process-default XKB rules (falling back to US); it does
/// not query the active X11/Wayland layout. refresh recompiles those defaults,
/// not the compositor's current layout. The application translates with the
/// session keymap instead (`input_source.SessionKeymap`); this map is the
/// fallback without one.
pub const LinuxKeyMap = opaque {
    extern fn linuxKeyMapInit() ?*LinuxKeyMap;

    pub fn init() ?*LinuxKeyMap {
        // Allocation failure leaves fixed labels available without a native context.
        return linuxKeyMapInit();
    }

    extern fn linuxKeyMapDeinit(*LinuxKeyMap) void;

    pub fn deinit(km: *LinuxKeyMap) void {
        linuxKeyMapDeinit(km);
    }

    extern fn linuxKeyMapRefresh(*LinuxKeyMap) void;

    pub fn refresh(km: *LinuxKeyMap) void {
        linuxKeyMapRefresh(km);
    }

    extern fn linuxKeyMapResetState(*LinuxKeyMap) void;

    /// Clears pending dead-key input; far cheaper than refresh.
    pub fn resetState(km: *LinuxKeyMap) void {
        linuxKeyMapResetState(km);
    }

    /// keycode is the xkbcommon keycode (evdev + 8).
    /// mods bit layout identical to MacOsKeyMap (see macos.zig).
    extern fn linuxKeyMapTranslate(
        *LinuxKeyMap,
        keycode: u32,
        mods: u8,
        is_dead: bool,
        buf: [*]u8,
        buf_len: usize,
    ) usize;

    pub fn keyToText(km: *LinuxKeyMap, input: root.KeyCodeFire) root.TextResult {
        const xkb_code = hid.hidToXkbKeycode(input.tap_keycode) orelse return .{};
        var result = root.TextResult{};
        result.len = @intCast(linuxKeyMapTranslate(
            km,
            xkb_code,
            hid.toPlatformMods(input.tap_modifiers),
            input.dead,
            &result.data,
            result.data.len,
        ));
        return result;
    }
};

/// The desktop session's own keymap and active layout group, read from the
/// compositor (Wayland) or the X server (X11) by platform/linux.c. Unlike the
/// windowing library's keymap it keeps dead keys, shown as their accents.
pub const Session = opaque {
    extern fn linuxSessionWayland(display: *anyopaque) ?*Session;
    extern fn linuxSessionX11() ?*Session;
    extern fn linuxSessionFromKeymap(text: [*]const u8, len: usize, group: u32) ?*Session;
    extern fn linuxSessionDeinit(*Session) void;
    extern fn linuxSessionSync(*Session) bool;
    extern fn linuxSessionAltGr(*Session) bool;
    extern fn linuxSessionKeysym(*Session, keycode: u32, shift: bool, level3: bool) u32;
    extern fn xkb_keysym_to_utf32(keysym: u32) u32;

    /// A private keyboard on the application's `wl_display`.
    pub fn wayland(display: *anyopaque) ?*Session {
        return linuxSessionWayland(display);
    }

    /// The core keyboard of the X server named by DISPLAY, on an own connection.
    pub fn x11() ?*Session {
        return linuxSessionX11();
    }

    /// A session from XKB keymap text in layout `group`; null if it does not compile.
    pub fn fromKeymap(text: []const u8, group: u32) ?*Session {
        return linuxSessionFromKeymap(text.ptr, text.len, group);
    }

    pub fn deinit(session: *Session) void {
        linuxSessionDeinit(session);
    }

    /// Takes in the keymap and group changes the session reported since the
    /// last call; call it when the windowing library reports a keymap change.
    /// Returns whether the session has a keymap.
    pub fn sync(session: *Session) bool {
        return linuxSessionSync(session);
    }

    /// Whether Right Alt is AltGr (ISO_Level3_Shift) in the active group.
    pub fn altgr(session: *Session) bool {
        return linuxSessionAltGr(session);
    }

    /// The character HID `usage` types in the active group, or 0 when it
    /// types none. A dead key types its accent.
    pub fn key(session: *Session, usage: u8, shift: bool, level3: bool) u32 {
        const code = hid.hidToXkbKeycode(usage) orelse return 0;
        const keysym = linuxSessionKeysym(session, code, shift, level3);
        return root.dead_keys.spacing(keysym) orelse xkb_keysym_to_utf32(keysym);
    }
};
