//! A timing field that takes a number or a variable, as in Onshape. A bound
//! field shows the variable as a chip with its value. Typing digits makes a
//! plain number, letters suggest variables, and an unknown name offers to
//! create a variable that starts with the field's previous value.
const std = @import("std");
const dvui = @import("dvui");
const p = @import("project");
const ui = @import("editor-ui");
const desktop = @import("desktop-core");
const input = desktop.timing_input;

pub const NewVariable = input.NewVariable;

pub const Edit = union(enum) {
    /// A plain number or an existing variable.
    set: p.Timing,
    /// Create this variable and bind the field to it.
    create: NewVariable,
};

pub const Field = struct {
    tag: []const u8,
    /// Placement in the parent, in design units.
    rect: dvui.Rect,
    value: p.Timing,
    variables: []const p.Variable,
    /// The smallest number the field takes; see `timing_input.parse`.
    min: u16 = 1,
    id_extra: usize = 0,
    size: f32 = 14,
    /// Focuses the field once, with its text selected.
    focus: bool = false,
    /// Drawn muted and read-only.
    enabled: bool = true,
};

/// Retained per field between frames.
const State = struct {
    /// The value whose text the entry shows while the user is not typing.
    shown: p.Timing = .{ .ms = 0 },
    initialized: bool = false,
    was_focused: bool = false,
    /// The offer to create a variable is open.
    creating: bool = false,
    create: NewVariable = .{ .ms = 0 },
    focus_value: bool = false,
};

const unit_w: f32 = 28;

/// Draws the field. Returns the edit the user made this frame.
pub fn draw(theme: ui.Theme, field: Field) ?Edit {
    const extra = field.id_extra +% std.hash.Wyhash.hash(0, field.tag);
    if (!field.enabled) {
        drawStatic(theme, field, extra);
        return null;
    }
    var result: ?Edit = null;
    var opts = ui.options(theme, field.rect, field.size);
    opts.tag = field.tag;
    opts.id_extra = extra;
    opts.background = true;
    opts.border = .all(1);
    opts.corners = .all(8);
    opts.padding = .{ .x = 10, .y = 6, .w = unit_w + 6, .h = 6 };
    var te: dvui.TextEntryWidget = undefined;
    te.init(@src(), .{ .text = .{ .internal = .{ .limit = p.Limits.variable_name_bytes } } }, opts);
    const id = te.data().id;
    var state = dvui.dataGet(null, id, "timing_field", State) orelse State{};
    const bound = variableOf(field);
    var focused = dvui.focusedWidgetIdInCurrentSubwindow() == id;
    if (field.focus and !focused) {
        dvui.focusWidget(id, null, null);
        focused = true;
    }
    // Show the field's value whenever the user is not typing.
    var programmatic = false;
    if (!focused and !state.creating and (!state.initialized or !std.meta.eql(state.shown, field.value))) {
        var buffer: [48]u8 = undefined;
        te.textSet(display(field.value, bound, &buffer), false);
        state.shown = field.value;
        state.initialized = true;
        programmatic = true;
    }
    // Focusing selects the text, so typing replaces the value.
    if (focused and (!state.was_focused or field.focus) and !state.creating) {
        var buffer: [48]u8 = undefined;
        te.textSet(display(field.value, bound, &buffer), true);
        programmatic = true;
    }

    const sug = dvui.suggestion(&te, .{ .open_on_text_change = false, .open_on_focus = false });
    const parsed = input.parse(te.getText(), field.variables, field.min);
    if (state.creating) {
        sug.close();
    } else if (te.text_changed and !programmatic) {
        switch (parsed) {
            .number => |ms| {
                sug.close();
                if (ms != field.value.ms or field.value.variable != null) result = .{ .set = .{ .ms = ms } };
                state.shown = .{ .ms = ms };
            },
            else => if (input.wantsSuggestions(te.getText())) {
                sug.selected_index = 0;
                sug.open();
            } else sug.close(),
        }
    }
    te.draw();
    const invalid = focused and (parsed == .out_of_range or parsed == .invalid);
    if (invalid) {
        const rs = te.data().borderRectScale();
        rs.r.outsetAll(1).stroke(te.data().options.cornersGet().scale(rs.s, dvui.CornerRect.Physical), .{
            .thickness = 2 * rs.s,
            .color = .{ .color = theme.danger },
            .after = true,
        });
    }
    if (sug.dropped()) {
        var indexes: [p.Limits.variables]usize = undefined;
        for (input.matches(te.getText(), field.variables, &indexes)) |index| {
            const variable = field.variables[index];
            const item = sug.addChoice();
            suggestionRow(theme, variable.name, variable.ms, index);
            const chosen = item.activeRect() != null;
            item.deinit();
            if (chosen) {
                sug.close();
                result = .{ .set = .{ .ms = variable.ms, .variable = variable.id } };
                state.shown = result.?.set;
                te.textSet(variable.name, false);
                dvui.focusWidget(null, null, null);
            }
        }
        if (parsed == .new_name) {
            const item = sug.addChoice();
            var buffer: [80]u8 = undefined;
            const text = std.fmt.bufPrint(&buffer, "+ New variable \u{201C}{s}\u{201D}…", .{parsed.new_name}) catch "+ New variable…";
            dvui.labelNoFmt(@src(), text, .{}, .{
                .font = ui.editorFont(text, 13),
                .color_text = .{ .color = theme.accent },
                .padding = .{ .x = 10, .y = 7, .w = 10, .h = 7 },
            });
            const chosen = item.activeRect() != null;
            item.deinit();
            if (chosen) {
                sug.close();
                beginCreate(&state, parsed.new_name, field.value.ms);
            }
        }
    }
    const anchor = te.data().borderRectScale().r;
    sug.deinit();
    const enter = te.enter_pressed;
    te.deinit();

    if (enter) {
        switch (parsed) {
            .number => dvui.focusWidget(null, null, null),
            .variable => |index| {
                const variable = field.variables[index];
                result = .{ .set = .{ .ms = variable.ms, .variable = variable.id } };
                state.shown = result.?.set;
                dvui.focusWidget(null, null, null);
            },
            .new_name => |name| beginCreate(&state, name, field.value.ms),
            .empty, .out_of_range, .invalid => {
                state.initialized = false;
                dvui.focusWidget(null, null, null);
            },
        }
    } else if (state.was_focused and !focused and !state.creating and !enter) {
        // Leaving the field keeps a variable's exact name and drops anything
        // else that is not a number.
        if (parsed == .variable) {
            const variable = field.variables[parsed.variable];
            if (field.value.variable != variable.id) result = .{ .set = .{ .ms = variable.ms, .variable = variable.id } };
        }
        state.initialized = false;
    }
    state.was_focused = focused;

    // The chip of a bound field, and the unit.
    const now_focused = dvui.focusedWidgetIdInCurrentSubwindow() == id;
    if (!now_focused and !state.creating) {
        if (bound) |variable| boundOverlay(theme, field, extra, variable.name, field.value.ms);
    }
    if (bound == null or now_focused or state.creating) unit(theme, field, extra);

    if (state.creating) {
        if (createPanel(theme, &state, field, anchor, extra)) |created| result = created;
    }
    dvui.dataSet(null, id, "timing_field", state);
    return result;
}

fn beginCreate(state: *State, name: []const u8, ms: u16) void {
    state.creating = true;
    state.create = NewVariable.init(name, @max(ms, 1));
    state.focus_value = true;
}

fn variableOf(field: Field) ?p.Variable {
    const id = field.value.variable orelse return null;
    for (field.variables) |variable| if (variable.id == id) return variable;
    return null;
}

fn display(value: p.Timing, bound: ?p.Variable, buffer: []u8) []const u8 {
    if (bound) |variable| return variable.name;
    return std.fmt.bufPrint(buffer, "{d}", .{value.ms}) catch "";
}

/// A read-only field: the chip or the number, muted.
fn drawStatic(theme: ui.Theme, field: Field, extra: usize) void {
    var opts = ui.options(theme, field.rect, field.size);
    opts.id_extra = extra;
    opts.tag = field.tag;
    opts.background = true;
    opts.border = .all(1);
    opts.corners = .all(8);
    opts.color_fill = .{ .color = ui.mix(theme.panel, theme.control, 0.5) };
    const box = dvui.box(@src(), .{}, opts);
    box.deinit();
    if (variableOf(field)) |variable| {
        var dim = theme;
        dim.accent = theme.muted;
        dim.control = ui.mix(theme.panel, theme.control, 0.5);
        boundOverlay(dim, field, extra, variable.name, field.value.ms);
        return;
    }
    var buffer: [16]u8 = undefined;
    const text = std.fmt.bufPrint(&buffer, "{d}", .{field.value.ms}) catch "";
    var muted = theme;
    muted.text = theme.muted;
    textAt(muted, text, .{ .x = field.rect.x + 10, .y = field.rect.y, .w = field.rect.w - unit_w - 16, .h = field.rect.h }, field.size, extra +% 1, 0);
    unit(theme, field, extra);
}

/// The "ms" at the right end of the field.
fn unit(theme: ui.Theme, field: Field, extra: usize) void {
    var muted = theme;
    muted.text = theme.muted;
    textAt(muted, "ms", .{ .x = field.rect.x + field.rect.w - unit_w - 6, .y = field.rect.y, .w = unit_w, .h = field.rect.h }, field.size - 1, extra +% 2, 1);
}

/// Covers the entry of a bound field with the variable chip and its value.
fn boundOverlay(theme: ui.Theme, field: Field, extra: usize, name: []const u8, ms: u16) void {
    const r = field.rect;
    const cover = dvui.box(@src(), .{}, .{
        .id_extra = extra,
        .rect = .{ .x = r.x + 1, .y = r.y + 1, .w = r.w - 2, .h = r.h - 2 },
        .background = true,
        .color_fill = .{ .color = theme.control },
        .corners = .all(7),
        .padding = .{},
        .margin = .{},
    });
    cover.deinit();
    var value_buffer: [16]u8 = undefined;
    const value = std.fmt.bufPrint(&value_buffer, "{d} ms", .{ms}) catch "";
    const value_w = ui.editorFont(value, field.size - 1).textSize(value).w;
    const chip_h = @min(r.h - 10, 24);
    const chip_w = @min(chipWidth(name, field.size - 1), r.w - value_w - 26);
    chip(theme, name, .{ .x = r.x + 5, .y = r.y + (r.h - chip_h) / 2, .w = chip_w, .h = chip_h }, field.size - 1, extra);
    var muted = theme;
    muted.text = theme.muted;
    textAt(muted, value, .{ .x = r.x + r.w - value_w - 10, .y = r.y, .w = value_w, .h = r.h }, field.size - 1, extra +% 3, 1);
}

/// Width of a variable chip for `name`.
pub fn chipWidth(name: []const u8, size: f32) f32 {
    return ui.editorFont("fx", size - 2).withWeight(.bold).textSize("fx").w + ui.editorFont(name, size).textSize(name).w + 22;
}

/// A variable as a tinted chip: "fx" and its name in the accent color.
pub fn chip(theme: ui.Theme, name: []const u8, r: dvui.Rect, size: f32, extra: usize) void {
    const box = dvui.box(@src(), .{}, .{
        .id_extra = extra,
        .rect = r,
        .background = true,
        .color_fill = .{ .color = ui.mix(theme.control, theme.accent, 0.2) },
        .corners = .all(6),
        .padding = .{},
        .margin = .{},
    });
    box.deinit();
    const fx_font = ui.editorFont("fx", size - 2).withWeight(.bold);
    const fx_w = fx_font.textSize("fx").w;
    dvui.labelNoFmt(@src(), "fx", .{ .align_y = 0.5 }, .{
        .id_extra = extra,
        .rect = .{ .x = r.x + 7, .y = r.y, .w = fx_w + 2, .h = r.h },
        .font = fx_font,
        .color_text = .{ .color = ui.mix(theme.accent, theme.text, 0.15) },
        .padding = .{},
        .margin = .{},
    });
    var tinted = theme;
    tinted.text = ui.mix(theme.accent, theme.text, 0.35);
    textAt(tinted, name, .{ .x = r.x + 7 + fx_w + 6, .y = r.y, .w = @max(0, r.w - fx_w - 18), .h = r.h }, size, extra +% 4, 0);
}

fn textAt(theme: ui.Theme, text: []const u8, r: dvui.Rect, size: f32, extra: usize, align_x: f32) void {
    dvui.labelNoFmt(@src(), text, .{ .align_x = align_x, .align_y = 0.5 }, .{
        .id_extra = extra,
        .rect = r,
        .font = ui.editorFont(text, size),
        .color_text = .{ .color = theme.text },
        .padding = .{},
        .margin = .{},
    });
}

/// One suggestion: the variable chip and its value.
fn suggestionRow(theme: ui.Theme, name: []const u8, ms: u16, index: usize) void {
    const row = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .id_extra = index,
        .expand = .horizontal,
        .min_size_content = .{ .w = 220, .h = 30 },
        .padding = .{ .x = 6, .y = 3, .w = 10, .h = 3 },
    });
    defer row.deinit();
    const w = chipWidth(name, 13);
    {
        const holder = dvui.box(@src(), .{}, .{
            .id_extra = index,
            .min_size_content = .{ .w = w, .h = 24 },
            .max_size_content = .{ .w = w, .h = 24 },
            .gravity_y = 0.5,
            .padding = .{},
            .margin = .{},
        });
        defer holder.deinit();
        chip(theme, name, .{ .x = 0, .y = 0, .w = w, .h = 24 }, 13, index);
    }
    var buffer: [16]u8 = undefined;
    const value = std.fmt.bufPrint(&buffer, "{d} ms", .{ms}) catch "";
    dvui.labelNoFmt(@src(), value, .{ .align_x = 1 }, .{
        .id_extra = index,
        .expand = .horizontal,
        .gravity_y = 0.5,
        .font = ui.editorFont(value, 12),
        .color_text = .{ .color = theme.muted },
        .margin = .{ .x = 16 },
    });
}

/// The offer below the field to create a variable from the typed name, with
/// the field's previous value prefilled.
fn createPanel(theme: ui.Theme, state: *State, field: Field, anchor: dvui.Rect.Physical, extra: usize) ?Edit {
    const scale = dvui.parentGet().screenRectScale(.{}).s / dvui.windowNaturalScale();
    const at = anchor.toNatural();
    const w: f32 = @max(field.rect.w, 300);
    const h: f32 = 96;
    const window = dvui.windowRect();
    var floating: dvui.FloatingWidget = undefined;
    floating.init(@src(), .{}, .{
        .id_extra = extra,
        .rect = .{
            .x = std.math.clamp(at.x, 8, @max(8, window.w - w * scale - 8)),
            .y = at.y + at.h + 4 * scale,
            .w = w * scale,
            .h = h * scale,
        },
        .background = true,
        .color_fill = .{ .color = theme.panel },
        .color_border = .{ .color = theme.accent },
        .border = .all(1),
        .corners = .all(10),
        .box_shadow = .{ .offset = .{ .x = 0, .y = 6 }, .fade = 18, .alpha = 0.3 },
        .padding = .{},
        .margin = .{},
    });
    defer floating.deinit();
    var result: ?Edit = null;
    textAt(theme, "+ Create", .{ .x = 12, .y = 10, .w = 70, .h = 26 }, 14, extra +% 10, 0);
    const name = state.create.nameSlice();
    chip(theme, name, .{ .x = 80, .y = 11, .w = @min(chipWidth(name, 13), w - 92), .h = 24 }, 13, extra +% 11);
    var value = state.create.ms;
    const entry = dvui.textEntryNumber(@src(), u16, .{ .value = &value, .min = 1, .max = p.variables.max_ms }, .{
        .id_extra = extra,
        .tag = "timing.create.value",
        .rect = .{ .x = 12, .y = 48, .w = 96, .h = 34 },
        .padding = .{ .x = 8, .y = 5, .w = 8, .h = 5 },
        .corners = .all(7),
        .font = ui.editorFont("0", 14),
    });
    if (entry.changed) state.create.ms = value;
    var muted = theme;
    muted.text = theme.muted;
    textAt(muted, "ms", .{ .x = 114, .y = 48, .w = 26, .h = 34 }, 13, extra +% 12, 0);
    if (state.focus_value) if (dvui.tagGet("timing.create.value")) |widget| {
        dvui.focusWidget(widget.id, null, null);
        state.focus_value = false;
    };
    const create = ui.iconButton(theme, null, "Create", "timing.create", .{ .x = w - 12 - 84, .y = 48, .w = 84, .h = 34 }, true);
    const cancel = ui.iconButton(theme, ui.control_icons.remove, "", "timing.create.cancel", .{ .x = w - 12 - 84 - 40, .y = 48, .w = 34, .h = 34 }, false);
    var escape = false;
    for (dvui.events()) |*event| switch (event.evt) {
        .key => |pressed| if (pressed.action == .down and pressed.code == .escape and !event.handled) {
            event.handle(@src(), floating.data());
            escape = true;
        },
        else => {},
    };
    if ((create or entry.enter_pressed) and state.create.ms > 0) {
        result = .{ .create = state.create };
        state.creating = false;
        state.initialized = false;
    } else if (cancel or escape) {
        state.creating = false;
        state.initialized = false;
    }
    return result;
}
