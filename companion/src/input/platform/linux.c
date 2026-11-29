#define _POSIX_C_SOURCE 200809L
#include <xkbcommon/xkbcommon.h>
#include <xkbcommon/xkbcommon-compose.h>
#include <xkbcommon/xkbcommon-x11.h>
#include <wayland-client.h>
#include <sys/mman.h>
#include <unistd.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    struct xkb_context *ctx;
    struct xkb_keymap  *keymap;
    struct xkb_state   *state;
    struct xkb_compose_table *compose_table;
    struct xkb_compose_state *compose_state;
    xkb_mod_index_t     idx_shift;
    xkb_mod_index_t     idx_ctrl;
    xkb_mod_index_t     idx_alt;
    xkb_mod_index_t     idx_logo;
    xkb_mod_index_t     idx_caps;
} LinuxKeyMap;

static void load_indices(LinuxKeyMap *km) {
    if (!km->keymap) {
        km->idx_shift = km->idx_ctrl = km->idx_alt =
            km->idx_logo = km->idx_caps = XKB_MOD_INVALID;
        return;
    }
    km->idx_shift = xkb_keymap_mod_get_index(km->keymap, XKB_MOD_NAME_SHIFT);
    km->idx_ctrl  = xkb_keymap_mod_get_index(km->keymap, XKB_MOD_NAME_CTRL);
    km->idx_alt   = xkb_keymap_mod_get_index(km->keymap, XKB_MOD_NAME_ALT);
    km->idx_logo  = xkb_keymap_mod_get_index(km->keymap, XKB_MOD_NAME_LOGO);
    km->idx_caps  = xkb_keymap_mod_get_index(km->keymap, XKB_MOD_NAME_CAPS);
}

/// xkbcommon requires a locale name; resolve it the way libc does for LC_CTYPE.
static const char *compose_locale(void) {
    const char *vars[] = { "LC_ALL", "LC_CTYPE", "LANG" };
    for (size_t i = 0; i < sizeof vars / sizeof vars[0]; i++) {
        const char *value = getenv(vars[i]);
        if (value && *value) return value;
    }
    return "C";
}

static void load_keymap(LinuxKeyMap *km) {
    if (km->state)  { xkb_state_unref(km->state);    km->state  = NULL; }
    if (km->keymap) { xkb_keymap_unref(km->keymap);  km->keymap = NULL; }
    if (km->compose_state) { xkb_compose_state_unref(km->compose_state); km->compose_state = NULL; }
    if (km->compose_table) { xkb_compose_table_unref(km->compose_table); km->compose_table = NULL; }

    km->keymap = xkb_keymap_new_from_names(km->ctx, NULL,
                                            XKB_KEYMAP_COMPILE_NO_FLAGS);
    if (!km->keymap) {
        const struct xkb_rule_names fallback = {
            .rules  = "evdev",
            .model  = "pc105",
            .layout = "us",
        };
        km->keymap = xkb_keymap_new_from_names(km->ctx, &fallback,
                                                XKB_KEYMAP_COMPILE_NO_FLAGS);
    }
    if (km->keymap) {
        km->state = xkb_state_new(km->keymap);
        km->compose_table = xkb_compose_table_new_from_locale(km->ctx, compose_locale(), XKB_COMPOSE_COMPILE_NO_FLAGS);
        if (km->compose_table) {
            km->compose_state = xkb_compose_state_new(km->compose_table, XKB_COMPOSE_STATE_NO_FLAGS);
        }
    }
    load_indices(km);
}

LinuxKeyMap *linuxKeyMapInit(void) {
    LinuxKeyMap *km = malloc(sizeof(LinuxKeyMap));
    if (!km) return NULL;
    km->ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    if (!km->ctx) { free(km); return NULL; }
    km->keymap = NULL;
    km->state  = NULL;
    km->compose_table = NULL;
    km->compose_state = NULL;
    load_keymap(km);
    return km;
}

void linuxKeyMapDeinit(LinuxKeyMap *km) {
    if (!km) return;
    if (km->compose_state) xkb_compose_state_unref(km->compose_state);
    if (km->compose_table) xkb_compose_table_unref(km->compose_table);
    if (km->state)  xkb_state_unref(km->state);
    if (km->keymap) xkb_keymap_unref(km->keymap);
    xkb_context_unref(km->ctx);
    free(km);
}

void linuxKeyMapRefresh(LinuxKeyMap *km) {
    if (km) load_keymap(km);
}

/// Drops pending dead-key/compose input without recompiling the keymap.
/// Modifier state needs no reset: every translation sets the full mask.
void linuxKeyMapResetState(LinuxKeyMap *km) {
    if (km && km->compose_state) xkb_compose_state_reset(km->compose_state);
}

static xkb_mod_mask_t mod_mask(xkb_mod_index_t idx) {
    return (idx != XKB_MOD_INVALID) ? (xkb_mod_mask_t)1u << idx : 0;
}

static void flush_compose(LinuxKeyMap *km) {
    if (!km->compose_state) return;
    xkb_compose_state_reset(km->compose_state);
}

size_t linuxKeyMapTranslate(LinuxKeyMap *km, uint32_t keycode, uint8_t mods,
                             bool is_dead, char *buf, size_t buf_len) {
    if (!km || !km->state) return 0;

    xkb_mod_mask_t depressed = 0, locked = 0;
    if (mods & 0x01) depressed |= mod_mask(km->idx_shift);
    if (mods & 0x02) depressed |= mod_mask(km->idx_ctrl);
    if (mods & 0x04) depressed |= mod_mask(km->idx_alt);
    if (mods & 0x08) depressed |= mod_mask(km->idx_logo);
    if (mods & 0x10) locked    |= mod_mask(km->idx_caps);
    xkb_state_update_mask(km->state, depressed, 0, locked, 0, 0, 0);

    if (is_dead) {
        if (km->compose_state) {
            flush_compose(km);
        }
        int written = xkb_state_key_get_utf8(km->state, keycode, buf, buf_len);
        return (size_t)(written > 0 ? written : 0);
    }

    if (km->compose_state) {
        xkb_keysym_t sym = xkb_state_key_get_one_sym(km->state, keycode);
        enum xkb_compose_feed_result feed = xkb_compose_state_feed(km->compose_state, sym);
        if (feed == XKB_COMPOSE_FEED_ACCEPTED) {
            enum xkb_compose_status status = xkb_compose_state_get_status(km->compose_state);
            if (status == XKB_COMPOSE_COMPOSING) return 0;
            if (status == XKB_COMPOSE_COMPOSED) {
                int written = xkb_compose_state_get_utf8(km->compose_state, buf, buf_len);
                xkb_compose_state_reset(km->compose_state);
                return (size_t)(written > 0 ? written : 0);
            }
            if (status == XKB_COMPOSE_CANCELLED) {
                xkb_compose_state_reset(km->compose_state);
                return 0;
            }
        }
    }

    int written = xkb_state_key_get_utf8(km->state, keycode, buf, buf_len);
    return (size_t)(written > 0 ? written : 0);
}

/* ─── Session keymap ──────────────────────────────────────────────────────
 * The desktop session's own keymap and active layout group, as the
 * compositor (Wayland) or X server (X11) reports them. SDL keeps the same
 * keymap privately but has no characters for dead keysyms.
 */

#define KEYCODE_LEFTSHIFT 50  /* evdev 42 + 8 */
#define KEYCODE_RIGHTALT 108  /* evdev 100 + 8 */

typedef struct {
    struct xkb_context *ctx;
    struct xkb_keymap  *keymap;
    struct xkb_state   *state;
    xkb_layout_index_t  group;
    xkb_mod_mask_t      shift;
    xkb_mod_mask_t      level3;
    bool                altgr;
    /* Wayland: a private keyboard on the application's display. */
    struct wl_display     *display;
    struct wl_event_queue *queue;
    struct wl_registry    *registry;
    struct wl_seat        *seat;
    struct wl_keyboard    *keyboard;
    /* X11: an own connection to the session's X server. */
    xcb_connection_t *xcb;
    int32_t           device;
} LinuxSession;

/// Finds the Shift and AltGr modifier masks of the active group by pressing
/// those keys on a scratch state. Right Alt is level 3 only where it is AltGr.
static void session_levels(LinuxSession *s) {
    s->shift = s->level3 = 0;
    s->altgr = false;
    if (!s->keymap) return;
    struct xkb_state *probe = xkb_state_new(s->keymap);
    if (!probe) return;
    xkb_state_update_mask(probe, 0, 0, 0, 0, 0, s->group);
    xkb_state_update_key(probe, KEYCODE_LEFTSHIFT, XKB_KEY_DOWN);
    s->shift = xkb_state_serialize_mods(probe, XKB_STATE_MODS_DEPRESSED);
    xkb_state_update_key(probe, KEYCODE_LEFTSHIFT, XKB_KEY_UP);
    s->altgr = xkb_state_key_get_one_sym(probe, KEYCODE_RIGHTALT) == XKB_KEY_ISO_Level3_Shift;
    if (s->altgr) {
        xkb_state_update_key(probe, KEYCODE_RIGHTALT, XKB_KEY_DOWN);
        s->level3 = xkb_state_serialize_mods(probe, XKB_STATE_MODS_DEPRESSED);
    }
    xkb_state_unref(probe);
}

static void session_set_group(LinuxSession *s, xkb_layout_index_t group) {
    if (s->group == group) return;
    s->group = group;
    session_levels(s);
}

/// Takes ownership of `keymap`; a failed compilation keeps the previous one.
static void session_set_keymap(LinuxSession *s, struct xkb_keymap *keymap) {
    if (!keymap) return;
    struct xkb_state *state = xkb_state_new(keymap);
    if (!state) { xkb_keymap_unref(keymap); return; }
    if (s->state)  xkb_state_unref(s->state);
    if (s->keymap) xkb_keymap_unref(s->keymap);
    s->keymap = keymap;
    s->state  = state;
    session_levels(s);
}

static void session_set_text(LinuxSession *s, const char *text, size_t len) {
    session_set_keymap(s, xkb_keymap_new_from_buffer(s->ctx, text, strnlen(text, len),
        XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS));
}

static LinuxSession *session_new(void) {
    LinuxSession *s = calloc(1, sizeof *s);
    if (!s) return NULL;
    s->ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
    if (!s->ctx) { free(s); return NULL; }
    return s;
}

void linuxSessionDeinit(LinuxSession *s) {
    if (!s) return;
    if (s->keyboard) {
        if (wl_keyboard_get_version(s->keyboard) >= WL_KEYBOARD_RELEASE_SINCE_VERSION)
            wl_keyboard_release(s->keyboard);
        else
            wl_keyboard_destroy(s->keyboard);
    }
    if (s->seat) {
        if (wl_seat_get_version(s->seat) >= WL_SEAT_RELEASE_SINCE_VERSION)
            wl_seat_release(s->seat);
        else
            wl_seat_destroy(s->seat);
    }
    if (s->registry) wl_registry_destroy(s->registry);
    if (s->queue) wl_event_queue_destroy(s->queue);
    if (s->display) wl_display_flush(s->display);
    if (s->xcb) xcb_disconnect(s->xcb);
    if (s->state)  xkb_state_unref(s->state);
    if (s->keymap) xkb_keymap_unref(s->keymap);
    xkb_context_unref(s->ctx);
    free(s);
}

/// A session from keymap text in layout `group`, or NULL if it does not compile.
LinuxSession *linuxSessionFromKeymap(const char *text, size_t len, uint32_t group) {
    LinuxSession *s = session_new();
    if (!s) return NULL;
    s->group = group;
    session_set_text(s, text, len);
    if (!s->state) { linuxSessionDeinit(s); return NULL; }
    return s;
}

static void keyboard_keymap(void *data, struct wl_keyboard *keyboard, uint32_t format, int32_t fd, uint32_t size) {
    (void)keyboard;
    if (format == WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 && size > 0) {
        char *text = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
        if (text != MAP_FAILED) {
            session_set_text(data, text, size);
            munmap(text, size);
        }
    }
    close(fd);
}

static void keyboard_modifiers(void *data, struct wl_keyboard *keyboard, uint32_t serial,
                               uint32_t depressed, uint32_t latched, uint32_t locked, uint32_t group) {
    (void)keyboard; (void)serial; (void)depressed; (void)latched; (void)locked;
    session_set_group(data, group);
}

static void keyboard_enter(void *data, struct wl_keyboard *keyboard, uint32_t serial,
                           struct wl_surface *surface, struct wl_array *keys) {
    (void)data; (void)keyboard; (void)serial; (void)surface; (void)keys;
}

static void keyboard_leave(void *data, struct wl_keyboard *keyboard, uint32_t serial, struct wl_surface *surface) {
    (void)data; (void)keyboard; (void)serial; (void)surface;
}

static void keyboard_key(void *data, struct wl_keyboard *keyboard, uint32_t serial, uint32_t time,
                         uint32_t key, uint32_t state) {
    (void)data; (void)keyboard; (void)serial; (void)time; (void)key; (void)state;
}

static void keyboard_repeat_info(void *data, struct wl_keyboard *keyboard, int32_t rate, int32_t delay) {
    (void)data; (void)keyboard; (void)rate; (void)delay;
}

static const struct wl_keyboard_listener keyboard_listener = {
    .keymap = keyboard_keymap,
    .enter = keyboard_enter,
    .leave = keyboard_leave,
    .key = keyboard_key,
    .modifiers = keyboard_modifiers,
    .repeat_info = keyboard_repeat_info,
};

static void seat_capabilities(void *data, struct wl_seat *seat, uint32_t capabilities) {
    LinuxSession *s = data;
    if ((capabilities & WL_SEAT_CAPABILITY_KEYBOARD) && !s->keyboard) {
        s->keyboard = wl_seat_get_keyboard(seat);
        if (s->keyboard) wl_keyboard_add_listener(s->keyboard, &keyboard_listener, s);
    }
}

static void seat_name(void *data, struct wl_seat *seat, const char *name) {
    (void)data; (void)seat; (void)name;
}

static const struct wl_seat_listener seat_listener = {
    .capabilities = seat_capabilities,
    .name = seat_name,
};

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t version) {
    LinuxSession *s = data;
    if (s->seat || strcmp(interface, wl_seat_interface.name) != 0) return;
    s->seat = wl_registry_bind(registry, name, &wl_seat_interface, version < 5 ? version : 5);
    if (s->seat) wl_seat_add_listener(s->seat, &seat_listener, s);
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)data; (void)registry; (void)name;
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

/// A private keyboard of the first seat on `display`, on its own event queue
/// so that the application's dispatch never runs these listeners.
LinuxSession *linuxSessionWayland(struct wl_display *display) {
    LinuxSession *s = session_new();
    if (!s) return NULL;
    s->display = display;
    s->queue = wl_display_create_queue(display);
    struct wl_display *wrapper = s->queue ? wl_proxy_create_wrapper(display) : NULL;
    if (!wrapper) { linuxSessionDeinit(s); return NULL; }
    wl_proxy_set_queue((struct wl_proxy *)wrapper, s->queue);
    s->registry = wl_display_get_registry(wrapper);
    wl_proxy_wrapper_destroy(wrapper);
    if (!s->registry) { linuxSessionDeinit(s); return NULL; }
    wl_registry_add_listener(s->registry, &registry_listener, s);
    /* Globals, then the seat's capabilities, then the keyboard's keymap. */
    for (int i = 0; i < 3; i++) {
        if (wl_display_roundtrip_queue(display, s->queue) < 0) { linuxSessionDeinit(s); return NULL; }
    }
    return s;
}

static void x11_load(LinuxSession *s) {
    struct xkb_keymap *keymap = xkb_x11_keymap_new_from_device(s->ctx, s->xcb, s->device, XKB_KEYMAP_COMPILE_NO_FLAGS);
    if (!keymap) return;
    struct xkb_state *state = xkb_x11_state_new_from_device(keymap, s->xcb, s->device);
    if (state) {
        s->group = xkb_state_serialize_layout(state, XKB_STATE_LAYOUT_EFFECTIVE);
        xkb_state_unref(state);
    }
    session_set_keymap(s, keymap);
}

/// The core keyboard of the X server named by DISPLAY.
LinuxSession *linuxSessionX11(void) {
    LinuxSession *s = session_new();
    if (!s) return NULL;
    s->xcb = xcb_connect(NULL, NULL);
    if (xcb_connection_has_error(s->xcb) ||
        !xkb_x11_setup_xkb_extension(s->xcb, XKB_X11_MIN_MAJOR_XKB_VERSION, XKB_X11_MIN_MINOR_XKB_VERSION,
                                     XKB_X11_SETUP_XKB_EXTENSION_NO_FLAGS, NULL, NULL, NULL, NULL) ||
        (s->device = xkb_x11_get_core_keyboard_device_id(s->xcb)) < 0) {
        linuxSessionDeinit(s);
        return NULL;
    }
    x11_load(s);
    return s;
}

/// Takes in the keymap and group changes that the session has reported since
/// the last call. Call it when the windowing library reports a keymap change.
/// Returns whether the session has a keymap.
bool linuxSessionSync(LinuxSession *s) {
    if (!s) return false;
    if (s->display && s->queue) wl_display_dispatch_queue_pending(s->display, s->queue);
    if (s->xcb) x11_load(s);
    return s->state != NULL;
}

bool linuxSessionAltGr(LinuxSession *s) {
    return s && s->altgr;
}

/// The keysym of `keycode` in the active group, or 0 (NoSymbol).
uint32_t linuxSessionKeysym(LinuxSession *s, uint32_t keycode, bool shift, bool level3) {
    if (!s || !s->state) return XKB_KEY_NoSymbol;
    xkb_state_update_mask(s->state, (shift ? s->shift : 0) | (level3 ? s->level3 : 0), 0, 0, 0, 0, s->group);
    return xkb_state_key_get_one_sym(s->state, keycode);
}
