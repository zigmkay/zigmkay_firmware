//! Retained physical editor over injected geometry and current owned captions.
//! Every key has two halves: the upper one shows and edits the tap, the lower
//! one the hold or autofire. Combos of the shown layer are keycaps of their
//! own; see `combo_caps_ui`.
const std = @import("std");
const dvui = @import("dvui");
const desktop = @import("desktop-core");
const layout = @import("layout-model");
const p = @import("project");
const ui = @import("editor-ui");
pub const combo_caps = @import("combo_caps_ui.zig");

/// The half of a key: what it does when tapped or when held.
pub const Part = enum { tap, hold };

pub const View = struct {
    choice: usize = 0,
    extend: bool = false,
    canvas_focus: bool = false,
    drag: ?desktop.chord_action.Action = null,
    /// The half whose editor is open on the primary key, drawn highlighted.
    open: ?Part = null,
    /// The half clicked this frame. The frame opens its editor.
    clicked: ?Part = null,
    /// Screen rectangle of the primary key, where its editor is anchored.
    anchor: ?dvui.Rect.Physical = null,
    /// Keys using this variable on the shown layer are outlined.
    highlight: ?p.VariableId = null,
    combos: combo_caps.View = .{},
    /// The strip below the keyboard is free for the combo bar: no pending
    /// edit or close question takes it.
    bar_free: bool = true,
    /// The combo bar took the strip this frame.
    combo_bar: bool = false,
};

pub const Frame = struct {
    snapshot: [32]u8,
    board_id: [8]u8,
    physical_layout: []const u8,
    geometry: []const layout.physical_layout.Key,
    labels: *const desktop.label_cache.LabelCache,
    /// OS keyboard captions, for combo legends drawn outside `labels`.
    host: *const desktop.host_palette.Cache,
    board_name: []const u8,
    fidelity: []const u8,
};

pub const Result = union(enum) {
    select: desktop.key_selection.Action,
    combo: desktop.combo_edit.Edit,
    encoders: desktop.key_selection.Action,
    chord: desktop.chord_action.Action,
};

/// Height of the strip at the bottom of the panel that explains the primary
/// key and holds its clipboard actions; see `key_editor_ui`.
pub const bar_height: f32 = 76;

pub fn draw(view: *View, model: *const desktop.model.Model, frame: Frame, theme: ui.Theme) !?Result {
    const actual = try model.id();
    if (!std.mem.eql(u8, &actual, &frame.snapshot)) return error.StaleKeyboardLabels;
    const doc = model.document();
    if (!std.mem.eql(u8, &frame.board_id, &doc.board_id) or !std.mem.eql(u8, frame.physical_layout, doc.physical_layout)) {
        return error.KeyboardBoardMismatch;
    }
    if (frame.labels.key_count != doc.key_ids.len or frame.labels.layer_count != doc.layers.len) return error.InvalidDimensions;
    const bounds = ui.panelRect(.physical);
    const a = dvui.currentWindow().arena();
    const output = try a.alloc(desktop.physical_view.DrawKey, frame.geometry.len);
    const pressed = try a.alloc(bool, doc.key_ids.len);
    @memset(pressed, false);
    // The canvas fills the panel between its header and the explanation strip;
    // geometry keeps its aspect.
    const area: desktop.physical_view.Rect = .{ .x = 20, .y = 64, .w = bounds.w - 40, .h = bounds.h - 64 - bar_height - 12 };
    const plan = try desktop.physical_view.plan(output, frame.geometry, frame.labels, model.layer, .{}, area, .{ .pressed = pressed });
    const box = ui.panel(theme, .physical);
    defer box.deinit();
    drawLayerChip(theme, doc.layers[model.layer].name, model.layer);
    var muted = theme;
    muted.text = theme.muted;
    const chip_width = layerChipWidth(theme, doc.layers[model.layer].name);
    var on_layer: usize = 0;
    for (doc.combos) |combo| on_layer += @intFromBool(combo.layer_id == doc.layers[model.layer].id);
    const detail = try std.fmt.allocPrint(a, "{s} · {s} · {d} {s}", .{
        frame.board_name,
        frame.fidelity,
        on_layer,
        if (on_layer == 1) "combo" else "combos",
    });
    const switch_left = bounds.w - 20 - view_switch_width;
    const controls_left = switch_left - combo_caps.header_width;
    ui.label(muted, detail, .{ .x = 20 + chip_width + 14, .y = 26, .w = @max(40, controls_left - chip_width - 50), .h = 18 }, 12);
    var result: ?Result = null;
    combo_caps.header(&view.combos, model, theme, switch_left - 12);
    if (try drawViewSwitch(view, theme, bounds.w)) |choice| {
        const captured = try desktop.key_selection.Action.capture(model, model.primary, false);
        if (choice == 1) result = .{ .encoders = captured };
    }
    view.canvas_focus = false;
    view.clicked = null;
    view.anchor = null;
    if (plan.len == 0) ui.label(theme, "Physical geometry unavailable", .{ .x = 20, .y = 110, .w = 600, .h = 30 }, 16);
    if (view.drag) |drag| drag.validate(model) catch {
        view.drag = null;
        if (dvui.dragName("key_chord")) dvui.dragEnd();
    };
    if (view.combos.picking) |picking| if (picking.target) |target| if (target >= doc.combos.len) {
        view.combos.picking = null;
    };
    // Key placements by key index, for the combo caps.
    const placed = try a.alloc(?desktop.physical_view.Placement, doc.key_ids.len);
    @memset(placed, null);
    for (plan) |item| if (item.placed.key_index < placed.len) {
        placed[item.placed.key_index] = item.placed;
    };
    const fitted = desktop.physical_view.fit(frame.geometry, area);
    const cap_list = try combo_caps.layout(&view.combos, model, placed, fitted);
    // Caps lie over the keys, so they take their pointer events first.
    if (combo_caps.input(&view.combos, cap_list, fitted, area)) |event| if (result == null) {
        result = switch (event) {
            .select => |chosen| blk: {
                view.clicked = chosen.part;
                break :blk .{ .combo = .{ .select = chosen.index } };
            },
            .move => |moved| .{ .combo = .{ .move = .{ .index = moved.index, .cap = moved.cap } } },
        };
    };
    combo_caps.escape(&view.combos);
    const outlined = try a.alloc(bool, doc.key_ids.len);
    if (view.highlight) |id| p.variables.keysUsing(doc, model.layer, id, outlined) else @memset(outlined, false);
    // Leader lines run behind the keys or, by default, over them.
    if (view.combos.lines_behind) combo_caps.drawLines(theme, model, cap_list, placed, outlined);
    for (plan) |item| try drawKey(view, model, frame, item, theme, &result);
    for (plan) |item| if (item.placed.key_index < outlined.len and outlined[item.placed.key_index]) {
        const r = ui.rect(item.placed.rect);
        const corner = @max(4, r.w * 0.12) + 3;
        const turn: ui.Turn = .{ .radians = item.placed.rotation, .pivot = r.center() };
        ui.turnedBox(.{ .x = r.x - 3, .y = r.y - 3, .w = r.w + 6, .h = r.h + 6 }, turn, .round(corner), theme.accent.opacity(0), theme.accent, 2.5);
    };
    const selected_combo = model.selectedCombo();
    if (!view.combos.lines_behind) combo_caps.drawLines(theme, model, cap_list, placed, outlined);
    combo_caps.outlineKeys(theme, cap_list, selected_combo, placed);
    combo_caps.outlinePicked(theme, &view.combos, placed);
    if (combo_caps.draw(theme, model, frame.host, cap_list, fitted, view.open)) |anchor| view.anchor = anchor;
    combo_caps.remember(&view.combos, model, frame.labels);
    // The combo bar replaces the key strip while a combo is selected or keys
    // are being picked.
    view.combo_bar = view.bar_free and (selected_combo != null or view.combos.picking != null);
    if (view.combo_bar) {
        const top = bounds.h - bar_height;
        ui.divider(theme, .{ .x = 20, .y = top, .w = bounds.w - 40, .h = 1 }, 0xba8);
        if (try combo_caps.bar(&view.combos, model, frame.labels, frame.host, theme, .{ .x = 20, .y = top, .w = bounds.w - 40, .h = bar_height })) |edit| {
            if (result == null) result = .{ .combo = edit };
        }
    }
    // A board with encoder actions shows its encoder between the halves; a
    // click opens the encoder editor like the Encoders segment.
    if (doc.encoders.len != 0) if (desktop.physical_view.encoderSlot(frame.geometry, desktop.physical_view.fit(frame.geometry, area))) |slot| {
        if (drawEncoder(theme, ui.rect(slot), model.layer) and result == null)
            result = .{ .encoders = try desktop.key_selection.Action.capture(model, model.primary, false) };
    };
    return result;
}

/// A round encoder knob with a notch at the top. Returns true when clicked.
fn drawEncoder(theme: ui.Theme, rect: dvui.Rect, layer: usize) bool {
    const layer_color = ui.layerColor(theme, layer);
    const radius = rect.w / 2;
    const clicked = dvui.button(@src(), "", .{}, .{
        .rect = rect,
        .tag = "keyboard.encoder",
        .background = true,
        .color_fill = .{ .color = theme.keycap },
        .color_fill_hover = .{ .color = ui.mix(theme.keycap, theme.text, 0.07) },
        .color_fill_press = .{ .color = ui.mix(theme.keycap, theme.text, 0.12) },
        .color_border = .{ .color = ui.mix(theme.keycap, layer_color, 0.65) },
        .border = .all(1.5),
        .corners = .all(radius),
        .padding = .{},
        .margin = .{},
    });
    const notch_w = @max(2, rect.w * 0.08);
    const notch = dvui.box(@src(), .{}, .{
        .rect = .{ .x = rect.x + radius - notch_w / 2, .y = rect.y + rect.h * 0.12, .w = notch_w, .h = rect.h * 0.28 },
        .background = true,
        .color_fill = .{ .color = layer_color },
        .corners = .all(notch_w / 2),
        .padding = .{},
        .margin = .{},
    });
    notch.deinit();
    return clicked;
}

fn layerChipWidth(theme: ui.Theme, name: []const u8) f32 {
    return @min(@as(f32, 220), ui.captionSize(name, theme.captionStyle(19, 0)).w + 44);
}

/// The edited layer as a pill in its color.
fn drawLayerChip(theme: ui.Theme, name: []const u8, layer: usize) void {
    const color = ui.layerColor(theme, layer);
    const width = layerChipWidth(theme, name);
    const chip = dvui.box(@src(), .{}, .{
        .rect = .{ .x = 20, .y = 18, .w = width, .h = 30 },
        .background = true,
        .color_fill = .{ .color = ui.mix(theme.panel, color, 0.2) },
        .color_border = .{ .color = color },
        .border = .all(1.5),
        .corners = .all(15),
        .padding = .{},
        .margin = .{},
        .tag = "keyboard.layer",
    });
    chip.deinit();
    const dot = dvui.box(@src(), .{}, .{
        .rect = .{ .x = 31, .y = 28, .w = 10, .h = 10 },
        .background = true,
        .color_fill = .{ .color = color },
        .corners = .all(5),
        .padding = .{},
        .margin = .{},
    });
    dot.deinit();
    // Key captions use key IDs (u16) as id_extra; stay above that range.
    var style = theme.captionStyle(19, 0x10000);
    style.align_x = 0;
    ui.caption(name, .{ .x = 48, .y = 18, .w = width - 56, .h = 30 }, style);
}

const view_switch_width: f32 = 64 + 88 + 8;

/// Keys and Encoders as a segmented control at the right of a panel `width`
/// wide. Keys is the canvas; Encoders opens its editor. Returns the chosen
/// segment when clicked.
fn drawViewSwitch(view: *View, theme: ui.Theme, width: f32) !?usize {
    const names = [_][]const u8{ "Keys", "Encoders" };
    const widths = [_]f32{ 64, 88 };
    const track_w: f32 = view_switch_width;
    const left = width - 20 - track_w;
    const track = dvui.box(@src(), .{}, .{
        .rect = .{ .x = left, .y = 16, .w = track_w, .h = 34 },
        .background = true,
        .color_fill = .{ .color = theme.control },
        .corners = .all(8),
        .padding = .{},
        .margin = .{},
    });
    track.deinit();
    var x: f32 = left + 4;
    var chosen: ?usize = null;
    for (names, widths, 0..) |name, segment, index| {
        var opts = ui.options(theme, .{ .x = x, .y = 20, .w = segment, .h = 26 }, 13);
        opts.id_extra = index;
        opts.tag = try std.fmt.allocPrint(dvui.currentWindow().arena(), "keyboard.view.{d}", .{index});
        opts.corners = .all(6);
        opts.padding = .{};
        opts.background = index == 0;
        opts.color_fill = .{ .color = ui.mix(theme.control, theme.text, 0.12) };
        opts.color_text = .{ .color = if (index == 0) theme.text else theme.muted };
        if (dvui.button(@src(), name, .{}, opts) and index != 0) chosen = index;
        x += segment;
    }
    view.choice = 0;
    return chosen;
}

/// The caption a transparent key falls through to, from the nearest lower
/// layer that assigns the key, or null when no layer does.
fn inheritedCaption(labels: *const desktop.label_cache.LabelCache, layer: usize, index: usize) ?[]const u8 {
    var lower = layer;
    while (lower > 0) {
        lower -= 1;
        const entry = labels.lookup(lower, index, .{});
        if (!isTransparent(entry.*)) return entry.caption;
    }
    return null;
}

fn isTransparent(content: desktop.label_cache.CachedKeyContent) bool {
    return if (content.label) |text| std.mem.eql(u8, text, "---") else false;
}

/// The key's action on the edited layer, or the one it falls through to.
fn resolvedAction(doc: p.Document, layer: usize, index: usize) ?p.Action {
    var current = layer + 1;
    while (current > 0) {
        current -= 1;
        if (doc.layers[current].actions[index]) |action| return action;
    }
    return null;
}

/// What each half of a key face shows.
pub const Legends = struct {
    tap: []const u8 = "",
    hold: []const u8 = "",
    /// The repeat interval in ms when the lower half autofires.
    autofire: ?u16 = null,
};

/// Splits a cached keycap caption into the legends of its two halves. A tap
/// and hold caption has the hold on its second line.
pub fn legends(action: ?p.Action, caption: []const u8) Legends {
    const value = action orelse return .{ .tap = caption };
    return switch (value) {
        .tap_hold => if (std.mem.indexOfScalar(u8, caption, '\n')) |split|
            .{ .tap = caption[0..split], .hold = caption[split + 1 ..] }
        else
            .{ .tap = caption },
        .hold_only => .{ .hold = caption },
        .tap_with_autofire => |autofire| .{ .tap = caption, .autofire = autofire.repeat_interval.ms },
        else => .{ .tap = caption },
    };
}

/// Draws one key with its tap and hold halves. Each half selects the key and
/// opens its editor, and accepts host-palette chord drops for that part. The
/// border carries the color of the edited layer; transparent keys show the
/// legend they fall through to, dimmed.
fn drawKey(
    view: *View,
    model: *const desktop.model.Model,
    frame: Frame,
    item: desktop.physical_view.DrawKey,
    theme: ui.Theme,
    result: *?Result,
) !void {
    const index = item.placed.key_index;
    const rect = ui.rect(item.placed.rect);
    const content = item.content;
    const transparent = isTransparent(content);
    // A selected combo takes the selection; its keys are outlined instead.
    const selected = model.selected[index] and model.selectedCombo() == null;
    const primary = selected and model.primary == index;
    const layer_color = ui.layerColor(theme, model.layer);
    const turned = item.placed.rotation != 0;
    const fill = if (selected) ui.mix(theme.keycap, layer_color, 0.14) else if (transparent) theme.panel else theme.keycap;
    const border = if (selected) layer_color else ui.mix(theme.keycap, layer_color, if (transparent) 0.3 else 0.65);
    const corner = @max(4, rect.w * 0.12);
    const thickness: f32 = if (selected) 2.5 else 1.5;
    const id = item.placed.id;
    // A turned key draws the same parts turned around its centre and takes
    // pointer events only inside its turned halves.
    const turn: ui.Turn = .{ .radians = item.placed.rotation, .pivot = rect.center() };
    const open = if (primary) view.open else null;
    const band_fill = if (open == .hold)
        ui.mix(fill, layer_color, 0.4)
    else
        ui.mix(fill, theme.bg, if (transparent) 0.25 else 0.45);
    const split = ui.drawKeycapFace(rect, turn, id, .{
        .fill = fill,
        .border = border,
        .band_fill = band_fill,
        .divider = ui.mix(fill, border, if (selected) 0.6 else 0.25),
        .thickness = thickness,
        .tap_highlight = if (open == .tap) ui.mix(fill, layer_color, 0.4) else null,
    });
    const halves = [2]dvui.Rect{
        .{ .x = rect.x, .y = rect.y, .w = rect.w, .h = split },
        .{ .x = rect.x, .y = rect.y + split, .w = rect.w, .h = rect.h - split },
    };
    const arena = dvui.currentWindow().arena();
    var anchor: ?dvui.Rect.Physical = null;
    inline for (.{ Part.tap, Part.hold }, 0..) |part, half| {
        const bounds = halves[half];
        var data: dvui.WidgetData = undefined;
        const hover = theme.text.opacity(0.07);
        const clear = theme.text.opacity(0);
        // The tap half keeps the key's historic tag for scripted clicks.
        const tag = if (part == .tap)
            try std.fmt.allocPrint(arena, "key.select.{d}", .{index})
        else
            try std.fmt.allocPrint(arena, "key.hold.{d}", .{index});
        const corners = if (part == .tap) topCorners(corner) else bottomCorners(corner);
        const hit: ?Hit = if (turned) .init(bounds, turn) else null;
        const clicked = if (hit) |shape| turnedButton(shape, .{
            .id_extra = @as(usize, id) * 2 + half,
            .tag = tag,
            .rect = shape.box,
            .padding = .{},
            .margin = .{},
            .data_out = &data,
        }) else dvui.button(@src(), "", .{}, .{
            .id_extra = @as(usize, id) * 2 + half,
            .tag = tag,
            .rect = bounds,
            .color_fill = .{ .color = clear },
            .color_fill_hover = .{ .color = hover },
            .color_fill_press = .{ .color = theme.text.opacity(0.12) },
            .border = .{},
            .corners = corners,
            .padding = .{},
            .margin = .{},
            .data_out = &data,
        });
        if (clicked and view.combos.picking != null) {
            if (combo_caps.pick(&view.combos, index)) |edit| if (result.* == null) {
                result.* = .{ .combo = edit };
            };
        } else if (clicked and result.* == null) {
            result.* = .{ .select = try desktop.key_selection.Action.capture(model, index, view.extend) };
            view.clicked = part;
        }
        const focused = dvui.focusedWidgetId() == data.id;
        if (focused) view.canvas_focus = true;
        const dropping = try acceptChordDrop(view, model, &data, index, part == .hold, hit, result);
        if (hit) |shape| {
            // The turned face shows hover, press, focus and drop targets.
            const pressed = dvui.captured(data.id);
            if (pressed or shape.contains(dvui.currentWindow().mouse_pt))
                keyPart(bounds, turn, id, 4 + half, corners, theme.text.opacity(if (pressed) 0.12 else 0.07), null, 0);
            if (focused or dropping)
                ui.turnedBox(bounds, turn, corners, clear, dvui.themeGet().focus, 2);
        }
        const r = data.borderRectScale().r;
        anchor = if (anchor) |previous| previous.unionWith(r) else r;
    }
    if (primary) view.anchor = anchor;

    const doc = model.document();
    const fallthrough = if (transparent) inheritedCaption(frame.labels, model.layer, index) else null;
    const text = if (transparent) fallthrough orelse "" else content.caption orelse content.label orelse "";
    const shown = legends(resolvedAction(doc, model.layer, index), text);
    const inset = @max(3, rect.w * 0.08);
    const scale = @min(1.2, item.scale);
    const hold_bounds: dvui.Rect = .{ .x = rect.x + inset, .y = rect.y + split + 2, .w = @max(1, rect.w - inset * 2), .h = @max(1, rect.h - split - 5) };
    ui.drawKeycapLegends(
        theme,
        rect,
        turn,
        id,
        item.scale,
        split,
        shown.tap,
        if (shown.autofire != null) "" else shown.hold,
        if (transparent) theme.muted else theme.text,
        theme.muted,
        !transparent,
        0,
    );
    if (shown.autofire) |interval| {
        drawAutofire(theme, hold_bounds, interval, id, scale, turn);
    }
}

const keyPart = ui.keycapPart;
const topCorners = ui.topCorners;
const bottomCorners = ui.bottomCorners;

/// The lower half of an autofire key: the repeat icon and the interval.
pub fn drawAutofire(theme: ui.Theme, bounds: dvui.Rect, interval: u16, id: u16, scale: f32, turn: ui.Turn) void {
    var buffer: [16]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, "{d}", .{interval}) catch "";
    const size = @max(9, 13 * scale);
    const font = ui.editorFont(text, size);
    const icon = size + 1;
    const width = icon + 4 + font.textSize(text).w;
    const x = bounds.x + (bounds.w - width) / 2;
    const y = bounds.y + (bounds.h - icon) / 2;
    dvui.icon(@src(), "autofire", ui.control_icons.autofire, .{}, .{
        .id_extra = id,
        .rect = turn.rect(.{ .x = x, .y = y, .w = icon, .h = icon }),
        .rotation = turn.radians,
        .color_text = .{ .color = theme.muted },
        .padding = .{},
        .margin = .{},
    });
    dvui.labelNoFmt(@src(), text, .{}, .{
        .id_extra = id,
        .rect = turn.rect(.{ .x = x + icon + 4, .y = bounds.y, .w = width - icon - 4 + 2, .h = bounds.h }),
        .rotation = turn.radians,
        .font = font,
        .color_text = .{ .color = theme.muted },
        .gravity_y = 0.5,
        .padding = .{},
        .margin = .{},
    });
}

/// Accepts a host-palette chord dropped on one half of a key. The hold half
/// takes modifiers; any other key dropped there becomes the tap. A turned
/// half only takes drops inside its turned shape. Returns whether a chord is
/// hovering over this half; an upright half draws its own focus border.
fn acceptChordDrop(view: *View, model: *const desktop.model.Model, data: *dvui.WidgetData, index: usize, held: bool, hit: ?Hit, result: *?Result) !bool {
    const drag = view.drag orelse return false;
    if (!dvui.dragName("key_chord")) return false;
    var hovering = false;
    for (dvui.events()) |*event| {
        if (!dvui.eventMatch(event, .{ .id = data.id, .r = data.borderRectScale().r, .drag_name = "key_chord" })) continue;
        if (event.evt != .mouse) continue;
        const mouse = event.evt.mouse;
        if (hit) |shape| if (!shape.contains(mouse.p)) continue;
        if (mouse.action == .position) {
            hovering = true;
            if (hit == null) data.focusBorder();
        }
        if (mouse.action == .release and mouse.button == .left) {
            event.handle(@src(), data);
            dvui.dragEnd();
            view.drag = null;
            const modifier = drag.chord.tap_keycode >= 224 and drag.chord.tap_keycode <= 231;
            if (result.* == null) result.* = .{ .chord = try drag.drop(model, index, held and modifier) };
        }
    }
    return hovering;
}

/// One half of a turned key: its upright half in canvas units, the turn, and
/// the screen geometry pointer events are tested against.
const Hit = struct {
    /// The upright bounding box of the turned half, in canvas units.
    box: dvui.Rect,
    half: dvui.Rect.Physical,
    pivot: dvui.Point.Physical,
    radians: f32,

    fn init(bounds: dvui.Rect, turn: ui.Turn) Hit {
        const parent = dvui.parentGet();
        var low: dvui.Point = .{ .x = std.math.floatMax(f32), .y = std.math.floatMax(f32) };
        var high: dvui.Point = .{ .x = -std.math.floatMax(f32), .y = -std.math.floatMax(f32) };
        for ([_]dvui.Point{ bounds.topLeft(), bounds.topRight(), bounds.bottomLeft(), bounds.bottomRight() }) |corner| {
            const turned = turn.point(corner);
            low = .{ .x = @min(low.x, turned.x), .y = @min(low.y, turned.y) };
            high = .{ .x = @max(high.x, turned.x), .y = @max(high.y, turned.y) };
        }
        return .{
            .box = .{ .x = low.x, .y = low.y, .w = high.x - low.x, .h = high.y - low.y },
            .half = parent.screenRectScale(bounds).r,
            .pivot = parent.screenRectScale(.{ .x = turn.pivot.x, .y = turn.pivot.y }).r.topLeft(),
            .radians = turn.radians,
        };
    }

    /// Whether a screen point lies on the turned half.
    fn contains(self: Hit, point: dvui.Point.Physical) bool {
        const d = point.diff(self.pivot);
        const cos = @cos(-self.radians);
        const sin = @sin(-self.radians);
        return self.half.contains(.{ .x = self.pivot.x + d.x * cos - d.y * sin, .y = self.pivot.y + d.x * sin + d.y * cos });
    }
};

/// A button over a turned half: it takes focus, tags and keyboard activation
/// like `dvui.button`, but only pointer events inside the turned shape, so
/// neighbouring keys keep the corners of its upright bounding box. The
/// caller draws its hover, press and focus on the turned face.
fn turnedButton(hit: Hit, opts: dvui.Options) bool {
    var button: dvui.ButtonWidget = undefined;
    button.init(@src(), .{}, opts);
    defer button.deinit();
    const wd = button.data();
    var clicked = false;
    for (dvui.events()) |*e| {
        if (!dvui.eventMatch(e, .{ .id = wd.id, .r = wd.borderRectScale().r })) continue;
        switch (e.evt) {
            .mouse => |me| {
                const inside = hit.contains(me.p);
                if (!inside and !dvui.captured(wd.id)) continue;
                if (me.action == .focus) {
                    e.handle(@src(), wd);
                    dvui.focusWidget(wd.id, null, e.num);
                } else if (me.action == .press and me.button.pointer()) {
                    e.handle(@src(), wd);
                    dvui.captureMouse(wd, e.num);
                    dvui.dragPreStart(me.button, me.p, .{});
                } else if (me.action == .release and me.button.pointer() and dvui.captured(wd.id)) {
                    e.handle(@src(), wd);
                    dvui.captureMouse(null, e.num);
                    dvui.dragEnd();
                    if (inside) {
                        dvui.refresh(null, @src(), wd.id);
                        clicked = true;
                    }
                } else if (me.action == .position) {
                    dvui.cursorSet(.hand);
                }
            },
            .key => |ke| if (ke.action == .down and ke.matchBind("activate")) {
                e.handle(@src(), wd);
                dvui.refresh(null, @src(), wd.id);
                clicked = true;
            },
            else => {},
        }
    }
    return clicked;
}

test "key legends split tap and hold captions by the action's parts" {
    const t = std.testing;
    const tap: p.Tap = .{ .key_press = .{ .tap_keycode = 4 } };
    const both = legends(.{ .tap_hold = .{ .tap = tap, .hold = .{ .layer_id = 1 }, .tapping_term = .{ .ms = 180 } } }, "A\nL1");
    try t.expectEqualStrings("A", both.tap);
    try t.expectEqualStrings("L1", both.hold);
    const held = legends(.{ .hold_only = .{ .layer_id = 1 } }, "L1");
    try t.expectEqualStrings("", held.tap);
    try t.expectEqualStrings("L1", held.hold);
    const repeat = legends(.{ .tap_with_autofire = .{
        .tap = tap,
        .initial_delay = .{ .ms = 300 },
        .repeat_interval = .{ .ms = 50 },
    } }, "A");
    try t.expectEqualStrings("A", repeat.tap);
    try t.expectEqual(@as(?u16, 50), repeat.autofire);
    try t.expectEqualStrings("A", legends(.{ .tap_only = tap }, "A").tap);
    try t.expectEqualStrings("K", legends(null, "K").tap);
}
