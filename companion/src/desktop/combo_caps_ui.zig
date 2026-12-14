//! Combo keycaps on the keyboard canvas, inspired by keymap-drawer. Each combo
//! of the shown layer is a keycap of its own with a tap and a hold half that
//! open the key editor's popovers. An anchored cap sits small on the gap
//! between its two trigger keys and grows to key size under the pointer;
//! dragging it away detaches it, drawn full size and linked to its keys by
//! leader lines. Dropping it back near the gap anchors it again, and the
//! selection bar's Reset position does the same.
//!
//! The canvas handles a cap's pointer events before the keys below it see
//! them, and draws the caps after the keys. Leader lines run over the keys or,
//! as an editor setting, behind them; either way they start at the edge of a
//! trigger key so its legends stay readable.
const std = @import("std");
const dvui = @import("dvui");
const desktop = @import("desktop-core");
const p = @import("project");
const ui = @import("editor-ui");
const timing_field = @import("timing-field-ui");
const keyboard = @import("keyboard_ui.zig");
const caps = desktop.combo_caps;
const Edit = desktop.combo_edit.Edit;
const Part = keyboard.Part;

pub const View = struct {
    /// Combo caps are drawn.
    shown: bool = true,
    /// Picking the trigger keys of a new combo, or new keys for one.
    picking: ?Picking = null,
    /// The cap under the pointer last frame; an anchored one is drawn grown.
    hover: ?usize = null,
    drag: ?Drag = null,
    /// Legends of the selected combo's trigger keys this frame.
    title: ?[2][]const u8 = null,
    /// Leader lines are drawn before the keys, so they show only in the gaps.
    lines_behind: bool = false,
};

pub const Picking = struct {
    /// The combo whose keys change; null creates a combo.
    target: ?usize = null,
    first: ?usize = null,
};

pub const Drag = struct { index: usize, point: caps.Point };

/// One combo cap as the frame draws it.
pub const Cap = struct {
    index: usize,
    keys: [2]usize,
    rect: dvui.Rect,
    /// The gap between its trigger keys.
    anchor: caps.Point,
    /// Away from the gap, linked to its keys by lines.
    detached: bool,
    /// Anchored and drawn at its small size.
    small: bool,
    action: p.Action,
};

/// What a cap's pointer did this frame.
pub const Input = union(enum) {
    select: struct { index: usize, part: Part },
    move: struct { index: usize, cap: ?p.ComboCap },
};

/// The combo color, shared with the Tutor's combo arcs.
pub fn tint(theme: ui.Theme) dvui.Color {
    return ui.layerColor(theme, 4);
}

/// Side of a full-size cap: a key without the canvas padding.
fn keySide(fitted: desktop.physical_view.Fit) f32 {
    return @max(1, fitted.scale - 2 * @min(3, fitted.scale * 0.06));
}

fn dvuiRect(r: desktop.physical_view.Rect) dvui.Rect {
    return .{ .x = r.x, .y = r.y, .w = r.w, .h = r.h };
}

fn keyRect(r: dvui.Rect) desktop.physical_view.Rect {
    return .{ .x = r.x, .y = r.y, .w = r.w, .h = r.h };
}

/// The caps of the shown layer, in combo order.
pub fn layout(
    view: *View,
    model: *const desktop.model.Model,
    placed: []const ?desktop.physical_view.Placement,
    fitted: desktop.physical_view.Fit,
) ![]Cap {
    const doc = model.document();
    const arena = dvui.currentWindow().arena();
    var list: std.ArrayList(Cap) = .empty;
    if (!view.shown or !std.math.isFinite(fitted.scale) or fitted.scale <= 0) return list.items;
    const layer = doc.layers[model.layer].id;
    const side = keySide(fitted);
    if (view.drag) |drag| if (drag.index >= doc.combos.len) {
        view.drag = null;
    };
    for (doc.combos, 0..) |combo, index| {
        if (combo.layer_id != layer) continue;
        const pair = desktop.combo_edit.keys(doc, index) orelse continue;
        const first = placed[pair[0]] orelse continue;
        const second = placed[pair[1]] orelse continue;
        const anchor = caps.gap(first.rect, second.rect);
        var point = anchor;
        var detached = false;
        if (combo.cap) |stored| {
            point = caps.toCanvas(stored, fitted);
            detached = true;
        }
        if (view.drag) |drag| if (drag.index == index) {
            point = drag.point;
            detached = true;
        };
        const grown = detached or view.hover == index;
        const r = caps.square(point, if (grown) side else side * caps.anchored_share);
        try list.append(arena, .{
            .index = index,
            .keys = pair,
            .rect = dvuiRect(r),
            .anchor = anchor,
            .detached = detached,
            .small = !grown,
            .action = combo.action,
        });
    }
    return list.items;
}

/// Handles the caps' pointer events before the keys see them: a click opens a
/// half, a drag moves the cap within `area`, the keyboard's canvas. Pointer
/// events inside `blocked`, canvas rectangles drawn over the caps such as the
/// encoder knobs, are left to those, unless a cap holds the pointer. Returns
/// what happened.
pub fn input(view: *View, list: []const Cap, fitted: desktop.physical_view.Fit, area: desktop.physical_view.Rect, blocked: []const dvui.Rect) ?Input {
    const parent = dvui.parentGet().screenRectScale(.{});
    const half = keySide(fitted) / 2;
    const inside: desktop.physical_view.Rect = .{
        .x = area.x + half,
        .y = area.y + half,
        .w = @max(0, area.w - 2 * half),
        .h = @max(0, area.h - 2 * half),
    };
    var result: ?Input = null;
    var hover: ?usize = null;
    const arena = dvui.currentWindow().arena();
    for (list) |cap| {
        const tag = std.fmt.allocPrint(arena, "combo.cap.{d}", .{cap.index}) catch "combo.cap";
        var button: dvui.ButtonWidget = undefined;
        button.init(@src(), .{}, .{
            .id_extra = cap.index,
            .tag = tag,
            .rect = cap.rect,
            .padding = .{},
            .margin = .{},
            .background = false,
        });
        defer button.deinit();
        const wd = button.data();
        const screen = wd.borderRectScale().r;
        const mouse = dvui.currentWindow().mouse_pt;
        if ((screen.contains(mouse) and !covered(blocked, canvasPoint(parent, mouse))) or dvui.captured(wd.id)) hover = cap.index;
        const split = screen.y + screen.h * ui.keycap_tap_share;
        for (dvui.events()) |*event| {
            if (!dvui.eventMatch(event, .{ .id = wd.id, .r = screen })) continue;
            if (event.evt == .mouse and !dvui.captured(wd.id) and covered(blocked, canvasPoint(parent, event.evt.mouse.p))) continue;
            switch (event.evt) {
                .mouse => |me| {
                    if (me.action == .focus) {
                        event.handle(@src(), wd);
                        dvui.focusWidget(wd.id, null, event.num);
                    } else if (me.action == .press and me.button.pointer()) {
                        event.handle(@src(), wd);
                        dvui.captureMouse(wd, event.num);
                        dvui.dragPreStart(me.button, me.p, .{ .name = "combo_cap" });
                    } else if (me.action == .motion and dvui.captured(wd.id)) {
                        event.handle(@src(), wd);
                        if (dvui.dragging(me.p, "combo_cap") != null)
                            view.drag = .{ .index = cap.index, .point = clamp(canvasPoint(parent, me.p), inside) };
                    } else if (me.action == .release and me.button.pointer() and dvui.captured(wd.id)) {
                        event.handle(@src(), wd);
                        dvui.captureMouse(null, event.num);
                        dvui.dragEnd();
                        const dragging = view.drag != null and view.drag.?.index == cap.index;
                        view.drag = null;
                        if (dragging) {
                            const cap_at = caps.drop(clamp(canvasPoint(parent, me.p), inside), cap.anchor, fitted);
                            if (result == null) result = .{ .move = .{ .index = cap.index, .cap = cap_at } };
                        } else if (screen.contains(me.p) and result == null) {
                            result = .{ .select = .{ .index = cap.index, .part = if (me.p.y < split) .tap else .hold } };
                        }
                    } else if (me.action == .position) {
                        dvui.cursorSet(if (view.drag != null) .arrow_all else .hand);
                    }
                },
                .key => |ke| if (ke.action == .down and ke.matchBind("activate")) {
                    event.handle(@src(), wd);
                    if (result == null) result = .{ .select = .{ .index = cap.index, .part = .tap } };
                },
                else => {},
            }
        }
    }
    view.hover = hover;
    return result;
}

fn covered(blocked: []const dvui.Rect, point: caps.Point) bool {
    for (blocked) |r| if (r.contains(.{ .x = point.x, .y = point.y })) return true;
    return false;
}

fn clamp(point: caps.Point, r: desktop.physical_view.Rect) caps.Point {
    return .{ .x = std.math.clamp(point.x, r.x, r.x + r.w), .y = std.math.clamp(point.y, r.y, r.y + r.h) };
}

fn canvasPoint(parent: dvui.RectScale, point: dvui.Point.Physical) caps.Point {
    const local = parent.pointFromPhysical(point);
    return .{ .x = local.x, .y = local.y };
}

/// Outlines the trigger keys of the selected combo.
pub fn outlineKeys(theme: ui.Theme, list: []const Cap, selected: ?usize, placed: []const ?desktop.physical_view.Placement) void {
    const index = selected orelse return;
    for (list) |cap| if (cap.index == index) for (cap.keys) |key| {
        const place = placed[key] orelse continue;
        const r = dvuiRect(place.rect);
        const corner = @max(4, r.w * 0.12) + 3;
        const turn: ui.Turn = .{ .radians = place.rotation, .pivot = r.center() };
        ui.turnedBox(.{ .x = r.x - 3, .y = r.y - 3, .w = r.w + 6, .h = r.h + 6 }, turn, .round(corner), tint(theme).opacity(0), tint(theme), 2.5);
    };
}

/// Leader lines of detached caps. The selected combo's lines are drawn in its
/// color, the others muted. Each line aims at its key's center but starts
/// where it leaves the key, outside any outline: the selected combo's, or
/// `outlined`, the keys using a highlighted variable.
pub fn drawLines(
    theme: ui.Theme,
    model: *const desktop.model.Model,
    list: []const Cap,
    placed: []const ?desktop.physical_view.Placement,
    outlined: []const bool,
) void {
    const selected = model.selectedCombo();
    var trigger: [2]?usize = .{ null, null };
    if (selected) |index| for (list) |cap| if (cap.index == index) {
        trigger = .{ cap.keys[0], cap.keys[1] };
    };
    for (list) |cap| if (cap.detached) {
        const chosen = selected == cap.index;
        for (cap.keys) |key| if (placed[key]) |place| {
            const target = cap.rect.center();
            // Outlines lie 3 points out and are 2.5 wide.
            const framed = trigger[0] == key or trigger[1] == key or (key < outlined.len and outlined[key]);
            const start = caps.keyEdge(place, .{ .x = target.x, .y = target.y }, if (framed) 4.5 else 0) orelse continue;
            leader(theme, .{ .x = target.x, .y = target.y }, start, chosen);
        };
    };
}

/// Every cap. `open` is the half whose editor is open on the selected combo.
/// Returns the selected cap's screen rectangle, where the editor is anchored.
pub fn draw(
    theme: ui.Theme,
    model: *const desktop.model.Model,
    list: []const Cap,
    fitted: desktop.physical_view.Fit,
    open: ?Part,
) ?dvui.Rect.Physical {
    const selected = model.selectedCombo();
    var anchor: ?dvui.Rect.Physical = null;
    const doc = model.document();
    for (list) |cap| {
        const chosen = selected == cap.index;
        const rect = drawCap(theme, doc, cap, fitted, chosen, if (chosen) open else null);
        if (chosen) anchor = rect;
    }
    return anchor;
}

fn leader(theme: ui.Theme, cap: caps.Point, key: caps.Point, chosen: bool) void {
    const parent = dvui.parentGet().screenRectScale(.{});
    const from = parent.pointToPhysical(.{ .x = cap.x, .y = cap.y });
    const to = parent.pointToPhysical(.{ .x = key.x, .y = key.y });
    const color = tint(theme).opacity(if (chosen) 0.95 else 0.4);
    var line: dvui.Path.Builder = .init(dvui.currentWindow().lifo());
    defer line.deinit();
    line.addPoint(from);
    line.addPoint(to);
    line.build().stroke(.{ .thickness = @as(f32, if (chosen) 2 else 1.25) * parent.s, .color = .{ .color = color } });
}

/// One cap: its face, its legends, and on hover what an empty half adds.
fn drawCap(theme: ui.Theme, doc: p.Document, cap: Cap, fitted: desktop.physical_view.Fit, chosen: bool, open: ?Part) dvui.Rect.Physical {
    const color = tint(theme);
    const r = cap.rect;
    const id: u16 = 0xC000 + @as(u16, @intCast(@min(cap.index, 0x3FFF)));
    const hovered = dvui.parentGet().screenRectScale(r).r.contains(dvui.currentWindow().mouse_pt);
    const fill = if (chosen) ui.mix(theme.keycap, color, 0.22) else ui.mix(theme.keycap, color, 0.1);
    const split = ui.drawKeycapFace(r, .{}, id, .{
        .fill = fill,
        .border = if (chosen or hovered) color else ui.mix(theme.keycap, color, 0.75),
        .band_fill = if (open == .hold) ui.mix(fill, color, 0.4) else ui.mix(fill, theme.bg, 0.4),
        .divider = ui.mix(fill, color, 0.4),
        .thickness = if (chosen) 2.5 else 1.5,
        .tap_highlight = if (open == .tap) ui.mix(fill, color, 0.4) else null,
    });
    // Hover and press shading over the half under the pointer.
    if (hovered and !cap.small) {
        const mouse = dvui.parentGet().screenRectScale(.{}).pointFromPhysical(dvui.currentWindow().mouse_pt);
        const upper = mouse.y < r.y + split;
        const corner = @max(4, r.w * 0.12);
        const half: dvui.Rect = if (upper)
            .{ .x = r.x, .y = r.y, .w = r.w, .h = split }
        else
            .{ .x = r.x, .y = r.y + split, .w = r.w, .h = r.h - split };
        ui.keycapPart(half, .{}, id, 5, if (upper) ui.topCorners(corner) else ui.bottomCorners(corner), theme.text.opacity(0.07), null, 0);
    }
    var buffer: [512]u8 = undefined;
    const caption = desktop.labels.keycap(cap.action, doc, &buffer);
    const shown = keyboard.legends(cap.action, if (cap.action == .none) "" else caption);
    // Legends shrink with the cap; keys draw theirs at fitted.scale / 45.
    const scale = fitted.scale / 45 * r.w / keySide(fitted);
    ui.drawKeycapLegends(theme, r, .{}, id, scale, split, shown.tap, if (cap.small or shown.autofire != null) "" else shown.hold, theme.text, theme.muted, true, 0);
    if (shown.autofire) |interval| if (!cap.small) {
        const inset = @max(3, r.w * 0.08);
        keyboard.drawAutofire(theme, .{ .x = r.x + inset, .y = r.y + split + 2, .w = @max(1, r.w - inset * 2), .h = @max(1, r.h - split - 5) }, interval, id, @min(1.2, scale), .{});
    };
    // An empty half offers what a click adds, as an empty key does.
    if (hovered and !cap.small) {
        const tap_empty = desktop.inspector_session.tapEmpty(desktop.inspector_session.tapPart(cap.action));
        const hold_empty = desktop.inspector_session.holdEmpty(desktop.inspector_session.holdPart(cap.action)) and cap.action != .tap_with_autofire;
        const size = @max(9, 12 * @min(1.2, scale));
        if (tap_empty) hint(theme, "+ Tap", .{ .x = r.x, .y = r.y, .w = r.w, .h = split }, size, id, 0);
        if (hold_empty) hint(theme, "+ Hold", .{ .x = r.x, .y = r.y + split, .w = r.w, .h = r.h - split }, size, id, 1);
    }
    return dvui.parentGet().screenRectScale(r).r;
}

fn hint(theme: ui.Theme, text: []const u8, bounds: dvui.Rect, size: f32, id: u16, part: usize) void {
    dvui.labelNoFmt(@src(), text, .{ .align_x = 0.5, .align_y = 0.5 }, .{
        .id_extra = @as(usize, id) * 2 + part,
        .rect = bounds,
        .font = ui.editorFont(text, size),
        .color_text = .{ .color = tint(theme) },
        .padding = .{},
        .margin = .{},
    });
}

// Picking trigger keys ----------------------------------------------------------

/// A key clicked while picking. Returns the edit once both keys are picked.
pub fn pick(view: *View, key: usize) ?Edit {
    const picking = &(view.picking orelse return null);
    const first = picking.first orelse {
        picking.first = key;
        return null;
    };
    // Clicking the first key again lets go of it.
    if (first == key) {
        picking.first = null;
        return null;
    }
    const target = picking.target;
    view.picking = null;
    return if (target) |index| .{ .keys = .{ .index = index, .keys = .{ first, key } } } else .{ .create = .{ first, key } };
}

/// Escape ends picking.
pub fn escape(view: *View) void {
    if (view.picking == null) return;
    for (dvui.events()) |*event| switch (event.evt) {
        .key => |pressed| if (pressed.action == .down and pressed.code == .escape and !event.handled) {
            event.handle(@src(), dvui.parentGet().data());
            view.picking = null;
        },
        else => {},
    };
}

/// Outlines the key picked first.
pub fn outlinePicked(theme: ui.Theme, view: *const View, placed: []const ?desktop.physical_view.Placement) void {
    const picking = view.picking orelse return;
    const key = picking.first orelse return;
    const place = placed[key] orelse return;
    const r = dvuiRect(place.rect);
    const turn: ui.Turn = .{ .radians = place.rotation, .pivot = r.center() };
    ui.turnedBox(.{ .x = r.x - 3, .y = r.y - 3, .w = r.w + 6, .h = r.h + 6 }, turn, .round(@max(4, r.w * 0.12) + 3), theme.accent.opacity(0), theme.accent, 2.5);
}

// The header ---------------------------------------------------------------------

/// Width of the header controls: the Combos toggle and + Combo.
pub const header_width: f32 = 104 + 8 + 96 + 12;

/// The Combos toggle and + Combo, ending at `right`.
pub fn header(view: *View, model: *const desktop.model.Model, theme: ui.Theme, right: f32) void {
    const add: dvui.Rect = .{ .x = right - 96, .y = 16, .w = 96, .h = 34 };
    const toggle: dvui.Rect = .{ .x = add.x - 8 - 104, .y = 16, .w = 104, .h = 34 };
    const color = tint(theme);
    var opts = ui.options(theme, toggle, 13);
    opts.tag = "combo.toggle";
    opts.background = true;
    opts.border = .all(1);
    opts.corners = .all(8);
    opts.padding = .{ .x = 30, .y = 6, .w = 10, .h = 6 };
    opts.color_fill = .{ .color = if (view.shown) ui.mix(theme.control, color, 0.22) else theme.control };
    opts.color_border = .{ .color = if (view.shown) color else theme.border };
    opts.color_text = .{ .color = if (view.shown) theme.text else theme.muted };
    if (dvui.button(@src(), "Combos", .{}, opts)) {
        view.shown = !view.shown;
        view.picking = null;
        view.hover = null;
    }
    dvui.icon(@src(), "combo.toggle.icon", ui.control_icons.combo, .{}, .{
        .rect = .{ .x = toggle.x + 10, .y = toggle.y + 9, .w = 16, .h = 16 },
        .color_text = .{ .color = if (view.shown) color else theme.muted },
        .padding = .{},
        .margin = .{},
    });
    const can_add = model.document().key_ids.len >= 2;
    if (ui.iconButtonEnabled(theme, ui.control_icons.add, "Combo", "combo.add", add, false, can_add)) {
        view.picking = .{};
        view.shown = true;
    }
}

// The selection bar --------------------------------------------------------------

/// The tap legend a key shows on `layer`, falling through transparent keys,
/// on one line.
pub fn legend(labels: *const desktop.label_cache.LabelCache, layer: usize, index: usize) []const u8 {
    if (index >= labels.key_count or labels.layer_count == 0) return "";
    var current = @min(layer, labels.layer_count - 1);
    while (true) {
        const entry = labels.lookup(current, index, .{});
        const transparent = if (entry.label) |value| std.mem.eql(u8, value, "---") else false;
        if (!transparent or current == 0) {
            if (transparent) return "";
            const caption = entry.caption orelse entry.label orelse "";
            const end = std.mem.indexOfScalar(u8, caption, '\n') orelse caption.len;
            return caption[0..end];
        }
        current -= 1;
    }
}

/// Records the legends of the selected combo's keys for the editor's title.
pub fn remember(view: *View, model: *const desktop.model.Model, labels: *const desktop.label_cache.LabelCache) void {
    view.title = null;
    const index = model.selectedCombo() orelse return;
    const pair = desktop.combo_edit.keys(model.document(), index) orelse return;
    view.title = .{ named(labels, model, pair[0]), named(labels, model, pair[1]) };
}

/// A key's legend, or its id when it shows none.
fn named(labels: *const desktop.label_cache.LabelCache, model: *const desktop.model.Model, key: usize) []const u8 {
    const shown = legend(labels, model.layer, key);
    return if (shown.len != 0) shown else model.document().key_ids[key];
}

/// While picking: what to click and a Cancel button. Otherwise, for the
/// selected combo: its keys with Change, its layer, its timeout, Reset
/// position and Delete.
/// `bounds` is the strip in panel coordinates.
pub fn bar(
    view: *View,
    model: *const desktop.model.Model,
    labels: *const desktop.label_cache.LabelCache,
    theme: ui.Theme,
    bounds: dvui.Rect,
) !?Edit {
    var muted = theme;
    muted.text = theme.muted;
    const row = bounds.y + 16;
    if (view.picking) |picking| {
        const text = if (picking.first == null)
            (if (picking.target == null) "Click the first key of the new combo · Esc cancels" else "Click the first new key · Esc cancels")
        else
            "Click the second key · Esc cancels";
        const pill: dvui.Rect = .{ .x = bounds.x, .y = row + 4, .w = 420, .h = 36 };
        const box = dvui.box(@src(), .{}, .{
            .rect = pill,
            .background = true,
            .color_fill = .{ .color = ui.mix(theme.panel, theme.accent, 0.12) },
            .color_border = .{ .color = theme.accent },
            .border = .all(1.5),
            .corners = .all(8),
            .padding = .{},
            .margin = .{},
            .tag = "combo.picking",
        });
        box.deinit();
        ui.label(theme, text, .{ .x = pill.x + 14, .y = pill.y + 9, .w = pill.w - 28, .h = 18 }, 14);
        if (ui.iconButton(theme, null, "Cancel", "combo.pick.cancel", .{ .x = bounds.x + bounds.w - 104, .y = row + 4, .w = 104, .h = 36 }, false))
            view.picking = null;
        return null;
    }
    const index = model.selectedCombo() orelse return null;
    const doc = model.document();
    const combo = doc.combos[index];
    const pair = desktop.combo_edit.keys(doc, index) orelse return null;
    var result: ?Edit = null;
    // The combo as a small cap in its color.
    const icon_box: dvui.Rect = .{ .x = bounds.x, .y = row, .w = 44, .h = 44 };
    const face = dvui.box(@src(), .{}, .{
        .rect = icon_box,
        .background = true,
        .color_fill = .{ .color = ui.mix(theme.keycap, tint(theme), 0.22) },
        .color_border = .{ .color = tint(theme) },
        .border = .all(2),
        .corners = .all(8),
        .padding = .{},
        .margin = .{},
        .tag = "combo.preview",
    });
    face.deinit();
    var buffer: [512]u8 = undefined;
    const caption = desktop.labels.keycap(combo.action, doc, &buffer);
    if (combo.action == .none) {
        dvui.icon(@src(), "combo.preview.icon", ui.control_icons.combo, .{}, .{
            .rect = .{ .x = icon_box.x + 13, .y = icon_box.y + 13, .w = 18, .h = 18 },
            .color_text = .{ .color = tint(theme) },
            .padding = .{},
            .margin = .{},
        });
    } else ui.caption(caption, .{ .x = icon_box.x + 5, .y = icon_box.y + 5, .w = icon_box.w - 10, .h = icon_box.h - 10 }, .{
        .color = theme.text,
        .secondary = theme.muted,
        .size = 18,
        .id_extra = 0x30101,
        .layers = theme.layers,
    });
    var x = bounds.x + 58;
    var heading = theme;
    heading.text = theme.text;
    ui.label(heading, "Combo", .{ .x = x, .y = row + 12, .w = 60, .h = 20 }, 15);
    x += 62;
    // The trigger keys as keycaps joined by "+".
    for (pair, 0..) |key, slot| {
        const shown = legend(labels, model.layer, key);
        const text = if (shown.len != 0) shown else doc.key_ids[key];
        var style = theme.captionStyle(15, 0x30110 + slot);
        style.align_x = 0.5;
        const w = @max(34, ui.captionSize(text, style).w + 16);
        const cap: dvui.Rect = .{ .x = x, .y = row + 5, .w = w, .h = 34 };
        const key_face = dvui.box(@src(), .{}, .{
            .id_extra = slot,
            .rect = cap,
            .background = true,
            .color_fill = .{ .color = theme.keycap },
            .color_border = .{ .color = tint(theme) },
            .border = .all(1.5),
            .corners = .all(6),
            .padding = .{},
            .margin = .{},
        });
        key_face.deinit();
        ui.caption(text, .{ .x = cap.x + 4, .y = cap.y + 4, .w = cap.w - 8, .h = cap.h - 8 }, style);
        x += w;
        if (slot == 0) {
            ui.label(muted, "+", .{ .x = x + 6, .y = row + 13, .w = 12, .h = 18 }, 14);
            x += 22;
        }
    }
    x += 10;
    if (ui.iconButton(theme, null, "Change", "combo.change", .{ .x = x, .y = row + 4, .w = 84, .h = 36 }, false)) {
        view.picking = .{ .target = index };
    }
    x += 84 + 22;
    ui.label(muted, "Layer", .{ .x = x, .y = row + 14, .w = 44, .h = 18 }, 12);
    x += 44;
    var names: [p.Limits.layers][]const u8 = undefined;
    for (doc.layers, 0..) |layer, i| names[i] = layer.name;
    var choice = model.layer;
    var layer_opts = ui.options(theme, .{ .x = x, .y = row + 4, .w = 170, .h = 36 }, 14);
    layer_opts.tag = "combo.layer";
    layer_opts.corners = .all(8);
    layer_opts.border = .all(1);
    layer_opts.background = true;
    layer_opts.padding = .{ .x = 30, .y = 6, .w = 10, .h = 6 };
    if (dvui.dropdown(@src(), names[0..doc.layers.len], .{ .choice = &choice }, .{}, layer_opts) and choice != model.layer and result == null)
        result = .{ .layer = .{ .index = index, .layer = doc.layers[choice].id } };
    const dot = dvui.box(@src(), .{}, .{
        .rect = .{ .x = x + 12, .y = row + 18, .w = 9, .h = 9 },
        .background = true,
        .color_fill = .{ .color = ui.layerColor(theme, model.layer) },
        .corners = .all(4.5),
        .padding = .{},
        .margin = .{},
    });
    dot.deinit();
    x += 170 + 22;
    ui.label(muted, "Within", .{ .x = x, .y = row + 14, .w = 50, .h = 18 }, 12);
    x += 52;
    const delete_w: f32 = 104;
    // Reset position gives up its label before the timeout field gives way.
    const right = bounds.x + bounds.w - delete_w - 8;
    const labelled = right - 148 - 16 - x >= 120;
    const reset_w: f32 = if (labelled) 148 else 40;
    const reset_x = right - reset_w;
    const field_w = @min(@as(f32, 230), reset_x - 16 - x);
    if (field_w >= 120) if (timing_field.draw(theme, .{
        .tag = "combo.timeout",
        .rect = .{ .x = x, .y = row + 4, .w = field_w, .h = 36 },
        .value = .{ .ms = combo.timeout.ms, .variable = combo.timeout_variable },
        .variables = doc.variables,
    })) |edit| if (result == null) {
        result = switch (edit) {
            .set => |timing| .{ .timeout = .{ .index = index, .timing = timing } },
            .create => |created| .{ .timeout = .{ .index = index, .timing = .{ .ms = created.ms }, .created = created } },
        };
    };
    // A detached cap goes back onto the gap between its keys.
    if (ui.iconButtonEnabled(theme, ui.control_icons.reset, if (labelled) "Reset position" else "", "combo.reset", .{ .x = reset_x, .y = row + 4, .w = reset_w, .h = 36 }, false, combo.cap != null) and result == null)
        result = .{ .move = .{ .index = index, .cap = null } };
    if (ui.dangerButton(theme, ui.control_icons.delete, "Delete", "combo.delete", .{ .x = bounds.x + bounds.w - delete_w, .y = row + 4, .w = delete_w, .h = 36 }) and result == null)
        result = .{ .delete = index };
    return result;
}
