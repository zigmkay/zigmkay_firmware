//! Encoder knobs in the keymap. A knob is split like a keycap: the upper half
//! shows what one clockwise step sends, the lower half the counter-clockwise
//! step. Encoder actions apply on every layer, so every layer shows the same.
//! Clicking a half opens the encoder editor on that direction.
const std = @import("std");
const dvui = @import("dvui");
const desktop = @import("desktop-core");
const layout = @import("layout-model");
const p = @import("project");
const ui = @import("editor-ui");
const editor = desktop.encoder_editor;

/// Key captions use key IDs (u16) and the layer chip 0x10000 as id_extra.
const caption_ids: usize = 0x50000;

/// What the knobs did this frame: the slot whose half was clicked, and the
/// knob under the pointer, whose card `card` draws.
pub const Drawn = struct {
    clicked: ?usize = null,
    hover: ?Hover = null,
};

pub const Hover = struct { knob: usize, rect: dvui.Rect };

/// The canvas rectangles of the knobs of `doc`, which lie over the combo caps.
pub fn rects(doc: p.Document, geometry: []const layout.physical_layout.Key, fitted: desktop.physical_view.Fit, buffer: []dvui.Rect) []const dvui.Rect {
    const knobs = @min(editor.knobs(doc.encoders.len), buffer.len);
    for (0..knobs) |knob| {
        const slot = desktop.physical_view.encoderSlot(geometry, fitted, knob, knobs) orelse return buffer[0..0];
        buffer[knob] = ui.rect(slot);
    }
    return buffer[0..knobs];
}

/// Draws every knob of `doc` in the gap between the halves of `geometry`.
pub fn draw(
    theme: ui.Theme,
    doc: p.Document,
    geometry: []const layout.physical_layout.Key,
    fitted: desktop.physical_view.Fit,
    layer: usize,
) Drawn {
    const knobs = editor.knobs(doc.encoders.len);
    var drawn: Drawn = .{};
    for (0..knobs) |knob| {
        const slot = desktop.physical_view.encoderSlot(geometry, fitted, knob, knobs) orelse return drawn;
        const r = ui.rect(slot);
        if (drawKnob(theme, doc, r, layer, knob)) |index| drawn.clicked = index;
        if (dvui.parentGet().screenRectScale(r).r.contains(dvui.currentWindow().mouse_pt)) drawn.hover = .{ .knob = knob, .rect = r };
    }
    return drawn;
}

/// One knob: face, notch, divider and both halves. Returns the slot of the
/// clicked half.
fn drawKnob(theme: ui.Theme, doc: p.Document, r: dvui.Rect, layer: usize, knob: usize) ?usize {
    const count = doc.encoders.len;
    const color = ui.layerColor(theme, layer);
    const radius = r.w / 2;
    const hovered = dvui.parentGet().screenRectScale(r).r.contains(dvui.currentWindow().mouse_pt);
    if (hovered) {
        const glow = dvui.box(@src(), .{}, .{
            .id_extra = knob,
            .rect = .{ .x = r.x - 4, .y = r.y - 4, .w = r.w + 8, .h = r.h + 8 },
            .background = true,
            .color_fill = .{ .color = color.opacity(0) },
            .color_border = .{ .color = color.opacity(0.3) },
            .border = .all(4),
            .corners = .all(radius + 4),
            .padding = .{},
            .margin = .{},
        });
        glow.deinit();
    }
    const tag = std.fmt.allocPrint(dvui.currentWindow().arena(), "keyboard.encoder.{d}", .{knob}) catch "keyboard.encoder";
    const pressed = dvui.button(@src(), "", .{}, .{
        .id_extra = knob,
        .rect = r,
        .tag = tag,
        .background = true,
        .color_fill = .{ .color = theme.keycap },
        .color_fill_hover = .{ .color = ui.mix(theme.keycap, theme.text, 0.07) },
        .color_fill_press = .{ .color = ui.mix(theme.keycap, theme.text, 0.12) },
        .color_border = .{ .color = if (hovered) color else ui.mix(theme.keycap, color, 0.65) },
        .border = .all(if (hovered) 2 else 1.5),
        .corners = .all(radius),
        .padding = .{},
        .margin = .{},
    });
    // A short notch at the top marks it as a knob.
    const notch_w = @max(2, r.w * 0.06);
    const notch = dvui.box(@src(), .{}, .{
        .id_extra = knob,
        .rect = .{ .x = r.x + radius - notch_w / 2, .y = r.y + r.h * 0.04, .w = notch_w, .h = r.h * 0.09 },
        .background = true,
        .color_fill = .{ .color = color },
        .corners = .all(notch_w / 2),
        .padding = .{},
        .margin = .{},
    });
    notch.deinit();
    const divider = dvui.box(@src(), .{}, .{
        .id_extra = knob,
        .rect = .{ .x = r.x + r.w * 0.14, .y = r.y + radius - 0.5, .w = r.w * 0.72, .h = 1 },
        .background = true,
        .color_fill = .{ .color = ui.mix(theme.keycap, theme.text, 0.14) },
        .padding = .{},
        .margin = .{},
    });
    divider.deinit();
    const turns = [_]editor.Direction{ .clockwise, .counter_clockwise };
    for (turns) |direction| {
        const index = editor.slotIndex(knob, direction);
        if (index >= count) continue;
        const upper = direction == .clockwise;
        half(theme, doc, .{
            .x = r.x + r.w * 0.12,
            .y = if (upper) r.y + r.h * 0.13 else r.y + radius + r.h * 0.03,
            .w = r.w * 0.76,
            .h = r.h * 0.34,
        }, index);
    }
    if (!pressed) return null;
    // The half under the pointer; a knob without a counter-clockwise slot
    // opens its clockwise one.
    const mouse = dvui.parentGet().screenRectScale(.{}).pointFromPhysical(dvui.currentWindow().mouse_pt);
    const direction: editor.Direction = if (mouse.y < r.y + radius) .clockwise else .counter_clockwise;
    const index = editor.slotIndex(knob, direction);
    return if (index < count) index else editor.slotIndex(knob, .clockwise);
}

/// One direction: its muted turn arrow and the action's keycap caption. An
/// empty direction shows only a fainter arrow, centred.
fn half(theme: ui.Theme, doc: p.Document, bounds: dvui.Rect, index: usize) void {
    const tap = doc.encoders[index];
    const empty = std.meta.eql(tap, @as(p.Tap, .{}));
    const arrow = @min(bounds.h * 0.8, bounds.w * 0.3);
    const arrow_x = if (empty) bounds.x + (bounds.w - arrow) / 2 else bounds.x;
    dvui.icon(@src(), "keyboard.encoder.turn", icon(editor.slot(index).direction), .{}, .{
        .id_extra = index,
        .rect = .{ .x = arrow_x, .y = bounds.y + (bounds.h - arrow) / 2, .w = arrow, .h = arrow },
        .color_text = .{ .color = if (empty) ui.mix(theme.keycap, theme.muted, 0.55) else theme.muted },
        .padding = .{},
        .margin = .{},
    });
    if (empty) return;
    var buffer: [256]u8 = undefined;
    const caption = desktop.labels.keycap(.{ .tap_only = tap }, doc, &buffer);
    const text_x = bounds.x + arrow + bounds.w * 0.04;
    ui.caption(caption, .{ .x = text_x, .y = bounds.y, .w = bounds.x + bounds.w - text_x, .h = bounds.h }, theme.captionStyle(bounds.h * 0.75, caption_ids + index));
}

fn icon(direction: editor.Direction) []const u8 {
    return switch (direction) {
        .clockwise => ui.control_icons.clockwise,
        .counter_clockwise => ui.control_icons.counter_clockwise,
    };
}

/// The hover card beside a knob: both directions spelled out, then what a
/// click does. It sits right of the knob, or left when the panel `width` wide
/// ends. Draw it after everything it may cover.
pub fn card(theme: ui.Theme, doc: p.Document, hover: Hover, width: f32) void {
    const count = doc.encoders.len;
    const line_h: f32 = 22;
    var lines: usize = 0;
    for ([_]editor.Direction{ .clockwise, .counter_clockwise }) |direction| {
        lines += @intFromBool(editor.slotIndex(hover.knob, direction) < count);
    }
    const w: f32 = 230;
    const h = 14 + @as(f32, @floatFromInt(lines)) * line_h + 20 + 10;
    const r = hover.rect;
    const right = r.x + r.w + 14;
    const x = if (right + w <= width - 8) right else r.x - 14 - w;
    const y = r.y + r.h / 2 - h / 2;
    const box = dvui.box(@src(), .{}, .{
        .rect = .{ .x = x, .y = y, .w = w, .h = h },
        .tag = "keyboard.encoder.card",
        .background = true,
        .color_fill = .{ .color = theme.control },
        .color_border = .{ .color = theme.border },
        .border = .all(1),
        .corners = .all(9),
        .padding = .{},
        .margin = .{},
    });
    box.deinit();
    var muted = theme;
    muted.text = theme.muted;
    var line: usize = 0;
    for ([_]editor.Direction{ .clockwise, .counter_clockwise }) |direction| {
        const index = editor.slotIndex(hover.knob, direction);
        if (index >= count) continue;
        const top = y + 12 + @as(f32, @floatFromInt(line)) * line_h;
        dvui.icon(@src(), "keyboard.encoder.card.turn", icon(direction), .{}, .{
            .id_extra = index,
            .rect = .{ .x = x + 14, .y = top + 3, .w = 14, .h = 14 },
            .color_text = .{ .color = theme.muted },
            .padding = .{},
            .margin = .{},
        });
        const tap = doc.encoders[index];
        var buffer: [256]u8 = undefined;
        const spelled = if (std.meta.eql(tap, @as(p.Tap, .{}))) "Nothing" else desktop.labels.tap(tap, &buffer);
        ui.label(if (std.meta.eql(tap, @as(p.Tap, .{}))) muted else theme, spelled, .{ .x = x + 36, .y = top, .w = w - 48, .h = 20 }, 13);
        line += 1;
    }
    ui.label(muted, "Click to edit the encoder", .{ .x = x + 14, .y = y + 12 + @as(f32, @floatFromInt(lines)) * line_h + 4, .w = w - 28, .h = 18 }, 12);
}
