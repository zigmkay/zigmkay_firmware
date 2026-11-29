const root = @import("../root.zig");
const hid = @import("../hid_to_platform.zig");

/// Opaque handle allocated by the C implementation in platform/windows.c.
/// Wraps the active HKL (keyboard layout handle) and dead-key state.
pub const WindowsKeyMap = opaque {
    extern fn windowsKeyMapInit() ?*WindowsKeyMap;

    pub fn init() ?*WindowsKeyMap {
        return windowsKeyMapInit();
    }

    extern fn windowsKeyMapDeinit(*WindowsKeyMap) void;

    pub fn deinit(km: *WindowsKeyMap) void {
        windowsKeyMapDeinit(km);
    }

    extern fn windowsKeyMapRefresh(*WindowsKeyMap) void;

    pub fn refresh(km: *WindowsKeyMap) void {
        windowsKeyMapRefresh(km);
    }

    /// mods bit layout identical to MacOsKeyMap (see macos.zig).
    extern fn windowsKeyMapTranslate(
        *WindowsKeyMap,
        vk: u8,
        mods: u8,
        is_dead: bool,
        buf: [*]u8,
        buf_len: usize,
    ) usize;

    extern "user32" fn GetKeyboardLayout(thread: u32) callconv(.winapi) ?*anyopaque;
    extern "user32" fn MapVirtualKeyExW(code: u32, map_type: u32, layout: ?*anyopaque) callconv(.winapi) u32;
    const MAPVK_VSC_TO_VK = 1;

    /// The virtual key of a physical key in the active layout. Letters, digits
    /// and punctuation are mapped from their scan code, because Windows layouts
    /// move these virtual keys (German swaps Y/Z and moves the umlauts).
    fn virtualKey(code: u8) ?u8 {
        if (hid.hidToWinScanCode(code)) |scan| {
            const vk = MapVirtualKeyExW(scan, MAPVK_VSC_TO_VK, GetKeyboardLayout(0));
            if (vk != 0 and vk <= 0xFF) return @intCast(vk);
        }
        return hid.hidToWinVk(code);
    }

    pub fn keyToText(km: *WindowsKeyMap, input: root.KeyCodeFire) root.TextResult {
        const vk = virtualKey(input.tap_keycode) orelse return .{};
        var result = root.TextResult{};
        result.len = @intCast(windowsKeyMapTranslate(
            km,
            vk,
            hid.toWindowsMods(input.tap_modifiers),
            input.dead,
            &result.data,
            result.data.len,
        ));
        return result;
    }
};
