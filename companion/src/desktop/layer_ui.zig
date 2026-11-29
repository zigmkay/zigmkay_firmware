//! Retained layer sidebar with the layout's timing variables below the
//! layers; draw returns one immutable document-operation intent.
const std = @import("std");
const dvui = @import("dvui");
const desktop = @import("desktop-core");
const ui = @import("editor-ui");
const p = @import("project");
const LayerId = p.LayerId;

pub const View = struct {
    observed: ?[32]u8 = null,
    selected: ?LayerId = null,
    name: [129]u8 = @splat(0),
    variables: Variables = .{},

    /// The variable whose uses the keyboard outlines: the hovered one, else
    /// the selected one.
    pub fn highlight(self: *const View) ?p.VariableId {
        return self.variables.hovered orelse self.variables.selected;
    }
};

/// State of the Variables section.
pub const Variables = struct {
    selected: ?p.VariableId = null,
    hovered: ?p.VariableId = null,
    /// A variable being added; selected once the document has it.
    expected: ?p.VariableId = null,
    /// The document and variable the name field was loaded from.
    observed: ?[32]u8 = null,
    observed_id: ?p.VariableId = null,
    name: [p.Limits.variable_name_bytes + 1]u8 = @splat(0),
    value: u16 = 0,
    focus_name: bool = false,
};

pub const Result = union(enum) {
    layer: desktop.layer_editor.Action,
    variable: desktop.variable_editor.Action,
};

const row_pitch: f32 = 46;
const row_height: f32 = 40;
/// Rows visible before the list scrolls; the rename field follows the list.
const visible_rows = 6;

pub fn draw(view: *View, model: *const desktop.model.Model, theme: ui.Theme) !?Result {
    const box = ui.panel(theme, .sidebar);
    defer box.deinit();
    const layers_result, const bottom = try drawLayers(view, model, theme);
    const variable_result = try drawVariables(&view.variables, model, theme, bottom + 22);
    if (layers_result) |action| return .{ .layer = action };
    if (variable_result) |action| return .{ .variable = action };
    return null;
}

/// The layer list and the rename field. Returns the requested operation and
/// the bottom of the rename field.
fn drawLayers(view: *View, model: *const desktop.model.Model, theme: ui.Theme) !struct { ?desktop.layer_editor.Action, f32 } {
    const digest = try model.id();
    const doc = model.document();
    const selected = doc.layers[model.layer];
    // Reload the name field when the document or the selected layer changes.
    if (view.observed == null or !std.mem.eql(u8, &view.observed.?, &digest) or view.selected != selected.id) {
        view.name = @splat(0);
        @memcpy(view.name[0..selected.name.len], selected.name);
        view.observed = digest;
        view.selected = selected.id;
    }
    var result: ?desktop.layer_editor.Action = null;
    ui.label(theme, "Layers", .{ .x = 20, .y = 20, .w = 160, .h = 26 }, 19);
    if (ui.iconButton(theme, ui.control_icons.add, "", "layer.add", .{ .x = 196, .y = 12, .w = 32, .h = 32 }, false)) {
        result = try desktop.layer_editor.capture(model, .add, selected.id, "");
    }
    const shown: f32 = @floatFromInt(@min(doc.layers.len, visible_rows));
    const list_height = shown * row_pitch;
    {
        const area = dvui.scrollArea(@src(), .{}, .{
            .rect = .{ .x = 12, .y = 52, .w = 216, .h = list_height },
            .padding = .{},
            .margin = .{},
            .background = false,
        });
        defer area.deinit();
        const list = dvui.box(@src(), .{}, .{
            .min_size_content = .{ .w = 216, .h = @as(f32, @floatFromInt(doc.layers.len)) * row_pitch },
            .padding = .{},
            .background = false,
        });
        defer list.deinit();
        for (doc.layers, 0..) |layer, i| {
            if (try drawRow(model, layer, i, theme)) |action| {
                if (result == null) result = try desktop.layer_editor.capture(model, action, layer.id, "");
            }
        }
    }
    const rename_y = 52 + list_height + 18;
    var muted = theme;
    muted.text = theme.muted;
    ui.label(muted, "Layer name", .{ .x = 20, .y = rename_y, .w = 200, .h = 18 }, 12);
    const rename = dvui.textEntry(
        @src(),
        .{ .text = .{ .buffer = &view.name } },
        ui.options(theme, .{ .x = 12, .y = rename_y + 22, .w = 148, .h = 34 }, 14),
    );
    const enter = rename.enter_pressed;
    rename.deinit();
    const rename_clicked = ui.iconButton(theme, null, "Rename", "layer.rename", .{ .x = 166, .y = rename_y + 22, .w = 62, .h = 34 }, false);
    if ((enter or rename_clicked) and result == null) {
        result = try desktop.layer_editor.capture(model, .rename, selected.id, std.mem.sliceTo(&view.name, 0));
    }
    return .{ result, rename_y + 22 + 34 };
}

// Variables ---------------------------------------------------------------------

const variable_pitch: f32 = 28;
const panel_bottom: f32 = 744 - 14;
const editor_height: f32 = 100;

/// The Variables section from `top` down: a header with an add button, one
/// row per variable with its value and use count, and the name and value of
/// the selected variable.
fn drawVariables(view: *Variables, model: *const desktop.model.Model, theme: ui.Theme, top: f32) !?desktop.variable_editor.Action {
    const doc = model.document();
    const digest = try model.id();
    var muted = theme;
    muted.text = theme.muted;
    var result: ?desktop.variable_editor.Action = null;
    ui.divider(theme, .{ .x = 12, .y = top - 12, .w = 216, .h = 1 }, 0x7a);
    ui.label(theme, "Variables", .{ .x = 20, .y = top, .w = 160, .h = 24 }, 17);
    if (ui.iconButton(theme, ui.control_icons.add, "", "variable.add", .{ .x = 196, .y = top - 4, .w = 32, .h = 32 }, false)) {
        var buffer: [40]u8 = undefined;
        const name = desktop.variable_editor.freshName(doc, "new_variable", &buffer);
        result = try desktop.variable_editor.capture(model, .add, 0, name, 100);
        view.expected = p.variables.nextId(doc);
    }
    if (view.expected) |expected| if (p.variables.find(doc, expected) != null) {
        view.selected = expected;
        view.expected = null;
        view.focus_name = true;
    };
    if (view.selected) |id| if (p.variables.find(doc, id) == null) {
        view.selected = null;
    };
    view.hovered = null;
    const list_top = top + 34;
    if (doc.variables.len == 0) {
        for ([_][]const u8{ "Name a timing once, such as the", "tapping term, and use it in every", "key and combo." }, 0..) |line, index| {
            ui.label(muted, line, .{ .x = 20, .y = list_top + @as(f32, @floatFromInt(index)) * 17, .w = 208, .h = 16 }, 12);
        }
        if (ui.iconButton(theme, null, "Add base variables", "variable.add_base", .{ .x = 12, .y = list_top + 60, .w = 216, .h = 32 }, false) and result == null)
            result = try desktop.variable_editor.capture(model, .add_base, 0, "", 0);
        return result;
    }
    const reserved: f32 = if (view.selected != null) editor_height else 0;
    const room = @max(variable_pitch * 2, panel_bottom - list_top - reserved);
    const list_height = @min(room, @as(f32, @floatFromInt(doc.variables.len)) * variable_pitch);
    {
        const area = dvui.scrollArea(@src(), .{}, .{
            .rect = .{ .x = 12, .y = list_top, .w = 216, .h = list_height },
            .padding = .{},
            .margin = .{},
            .background = false,
        });
        defer area.deinit();
        const list = dvui.box(@src(), .{}, .{
            .min_size_content = .{ .w = 216, .h = @as(f32, @floatFromInt(doc.variables.len)) * variable_pitch },
            .padding = .{},
            .background = false,
        });
        defer list.deinit();
        // Rows leave room for the scroll bar when the list scrolls.
        const scrolls = @as(f32, @floatFromInt(doc.variables.len)) * variable_pitch > list_height + 0.5;
        const row_w: f32 = if (scrolls) 206 else 216;
        for (doc.variables, 0..) |variable, index| {
            if (try variableRow(view, doc, variable, index, row_w, theme)) view.selected = if (view.selected == variable.id) null else variable.id;
        }
    }
    const selected_id = view.selected orelse return result;
    const variable = p.variables.find(doc, selected_id) orelse return result;
    // Reload the fields when the document or the selected variable changes.
    if (view.observed == null or !std.mem.eql(u8, &view.observed.?, &digest) or view.observed_id != variable.id) {
        view.name = @splat(0);
        @memcpy(view.name[0..variable.name.len], variable.name);
        view.value = variable.ms;
        view.observed = digest;
        view.observed_id = variable.id;
    }
    const y = list_top + list_height + 10;
    ui.label(muted, "Name", .{ .x = 14, .y = y, .w = 100, .h = 16 }, 12);
    ui.label(muted, "Value (ms)", .{ .x = 142, .y = y, .w = 80, .h = 16 }, 12);
    const typed = std.mem.sliceTo(&view.name, 0);
    const name_ok = p.variables.nameValid(typed);
    var name_opts = ui.options(theme, .{ .x = 12, .y = y + 18, .w = 124, .h = 32 }, 13);
    name_opts.tag = "variable.name";
    name_opts.border = .all(1);
    name_opts.background = true;
    if (!name_ok) name_opts.color_border = .{ .color = theme.danger };
    const name_entry = dvui.textEntry(@src(), .{ .text = .{ .buffer = view.name[0..p.Limits.variable_name_bytes] } }, name_opts);
    const name_id = name_entry.data().id;
    if (view.focus_name) {
        dvui.focusWidget(name_id, null, null);
        name_entry.textSet(variable.name, true);
        view.focus_name = false;
    }
    const name_enter = name_entry.enter_pressed;
    name_entry.deinit();
    const name_focused = dvui.focusedWidgetIdInCurrentSubwindow() == name_id;
    const name_left = dvui.dataGet(null, name_id, "was_focused", bool) orelse false;
    dvui.dataSet(null, name_id, "was_focused", name_focused);
    const current_name = std.mem.sliceTo(&view.name, 0);
    if ((name_enter or (name_left and !name_focused)) and result == null and
        p.variables.nameValid(current_name) and !std.mem.eql(u8, current_name, variable.name))
    {
        if (p.variables.findName(doc, current_name) == null)
            result = try desktop.variable_editor.capture(model, .rename, variable.id, current_name, 0);
    }
    var value = view.value;
    const value_entry = dvui.textEntryNumber(@src(), u16, .{ .value = &value, .min = 1, .max = p.variables.max_ms }, .{
        .rect = .{ .x = 140, .y = y + 18, .w = 54, .h = 32 },
        .tag = "variable.value",
        .padding = .{ .x = 7, .y = 5, .w = 7, .h = 5 },
        .corners = .all(6),
        .font = ui.editorFont("0", 13),
    });
    if (value_entry.changed) view.value = value;
    const value_focused = if (dvui.tagGet("variable.value")) |widget| dvui.focusedWidgetIdInCurrentSubwindow() == widget.id else false;
    const value_left = dvui.dataGet(null, name_id, "value_was_focused", bool) orelse false;
    dvui.dataSet(null, name_id, "value_was_focused", value_focused);
    if ((value_entry.enter_pressed or (value_left and !value_focused)) and result == null and view.value != variable.ms and view.value > 0)
        result = try desktop.variable_editor.capture(model, .set_value, variable.id, "", view.value);
    if (ui.iconButton(theme, ui.control_icons.delete, "", "variable.delete", .{ .x = 198, .y = y + 18, .w = 30, .h = 32 }, false) and result == null)
        result = try desktop.variable_editor.capture(model, .delete, variable.id, "", 0);
    const uses = p.variables.uses(doc, variable.id);
    var first: [96]u8 = undefined;
    var second: [96]u8 = undefined;
    var lines: [2][]const u8 = undefined;
    var warn = false;
    if (!name_ok) {
        lines = .{ "Use letters, digits and _, not", "starting with a digit." };
        warn = true;
    } else if (p.variables.findName(doc, current_name)) |other| {
        if (other.id != variable.id) {
            lines = .{ "Another variable has this name.", "" };
            warn = true;
        } else lines = describeUses(uses, variable.ms, &first, &second);
    } else lines = describeUses(uses, variable.ms, &first, &second);
    for (lines, 0..) |line, index| {
        var tint = theme;
        tint.text = if (warn) theme.danger else theme.muted;
        ui.label(tint, line, .{ .x = 14, .y = y + 56 + @as(f32, @floatFromInt(index)) * 15, .w = 214, .h = 15 }, 11);
    }
    return result;
}

/// Two lines about where a variable is used and what deleting it does.
fn describeUses(uses: p.variables.Uses, ms: u16, first: []u8, second: []u8) [2][]const u8 {
    if (uses.fields == 0) return .{ "Not used yet. Type its name", "into a timing field to use it." };
    var keys: [32]u8 = undefined;
    var combos: [32]u8 = undefined;
    const key_text = if (uses.keys == 0) "" else std.fmt.bufPrint(&keys, "{d} key{s}", .{ uses.keys, if (uses.keys == 1) "" else "s" }) catch "";
    const combo_text = if (uses.combos == 0) "" else std.fmt.bufPrint(&combos, "{d} combo{s}", .{ uses.combos, if (uses.combos == 1) "" else "s" }) catch "";
    const joiner = if (key_text.len != 0 and combo_text.len != 0) " · " else "";
    return .{
        std.fmt.bufPrint(first, "Used by {s}{s}{s}.", .{ key_text, joiner, combo_text }) catch "",
        std.fmt.bufPrint(second, "Deleting it keeps {d} ms in each use.", .{ms}) catch "",
    };
}

/// One variable: its name, value and use count. Returns true when clicked.
fn variableRow(view: *Variables, doc: p.Document, variable: p.Variable, index: usize, w: f32, theme: ui.Theme) !bool {
    const y = @as(f32, @floatFromInt(index)) * variable_pitch;
    const current = view.selected == variable.id;
    const arena = dvui.currentWindow().arena();
    var widget: dvui.ButtonWidget = undefined;
    widget.init(@src(), .{}, .{
        .id_extra = index,
        .tag = try std.fmt.allocPrint(arena, "variable.select.{s}", .{variable.name}),
        .rect = .{ .x = 0, .y = y, .w = w, .h = variable_pitch - 2 },
        .background = true,
        .color_fill = .{ .color = if (current) ui.mix(theme.panel, theme.accent, 0.2) else theme.panel },
        .color_fill_hover = .{ .color = if (current) ui.mix(theme.panel, theme.accent, 0.26) else ui.mix(theme.panel, theme.text, 0.06) },
        .color_border = .{ .color = theme.accent },
        .border = .all(if (current) 1 else 0),
        .corners = .all(7),
        .padding = .{},
        .margin = .{},
    });
    widget.processEvents();
    widget.drawBackground();
    if (widget.hovered()) view.hovered = variable.id;
    const clicked = widget.clicked();
    widget.deinit();
    rowText(theme.text, variable.name, .{ .x = 9, .y = y, .w = w - 110, .h = variable_pitch - 2 }, 12.5, index * 4, 0);
    var value_buffer: [16]u8 = undefined;
    rowText(theme.text, std.fmt.bufPrint(&value_buffer, "{d} ms", .{variable.ms}) catch "", .{ .x = w - 104, .y = y, .w = 52, .h = variable_pitch - 2 }, 12, index * 4 + 1, 1);
    const uses = p.variables.uses(doc, variable.id).fields;
    var uses_buffer: [16]u8 = undefined;
    const uses_text = std.fmt.bufPrint(&uses_buffer, "{d} use{s}", .{ uses, if (uses == 1) "" else "s" }) catch "";
    rowText(theme.muted, uses_text, .{ .x = w - 50, .y = y, .w = 42, .h = variable_pitch - 2 }, 11, index * 4 + 2, 1);
    return clicked;
}

fn rowText(tint: dvui.Color, text: []const u8, r: dvui.Rect, size: f32, id: usize, align_x: f32) void {
    dvui.labelNoFmt(@src(), text, .{ .align_x = align_x, .align_y = 0.5 }, .{
        .id_extra = id,
        .rect = r,
        .font = ui.editorFont(text, size),
        .color_text = .{ .color = tint },
        .padding = .{},
        .margin = .{},
    });
}

/// Draws one layer row: a select area, the colored position badge, the name
/// and the duplicate and delete buttons. The selected row is tinted with its
/// layer color. Returns the operation the user requested.
fn drawRow(model: *const desktop.model.Model, layer: anytype, i: usize, theme: ui.Theme) !?desktop.layer_editor.Kind {
    const arena = dvui.currentWindow().arena();
    const y = @as(f32, @floatFromInt(i)) * row_pitch;
    const accent = ui.layerColor(theme, i);
    const current = model.layer == i;
    var requested: ?desktop.layer_editor.Kind = null;
    var opts = ui.options(theme, .{ .x = 0, .y = y, .w = 216, .h = row_height }, 15);
    opts.id_extra = i;
    opts.tag = try std.fmt.allocPrint(arena, "layer.select.{d}", .{layer.id});
    opts.corners = .all(10);
    {
        var background = opts;
        background.id_extra = 1000 + i;
        background.tag = null;
        background.background = current;
        background.color_fill = .{ .color = ui.mix(theme.panel, accent, 0.2) };
        background.color_border = .{ .color = accent };
        background.border = .all(if (current) 1.5 else 0);
        const card = dvui.box(@src(), .{}, background);
        card.deinit();
    }
    // The select button leaves room for the duplicate and delete buttons.
    opts.background = false;
    opts.border = .{};
    opts.rect.?.w = 156;
    if (dvui.button(@src(), "", .{}, opts)) requested = .select;
    const badge = dvui.box(@src(), .{}, .{
        .rect = .{ .x = 10, .y = y + 7, .w = 26, .h = 26 },
        .background = true,
        .color_fill = .{ .color = accent },
        .corners = .all(8),
        .padding = .{},
        .margin = .{},
        .id_extra = i,
    });
    badge.deinit();
    var number: [4]u8 = undefined;
    var white = theme;
    white.text = ui.color(0xFFFFFF);
    const digits = std.fmt.bufPrint(&number, "{d}", .{i}) catch "?";
    ui.caption(digits, .{ .x = 10, .y = y + 7, .w = 26, .h = 26 }, .{ .color = white.text, .secondary = white.text, .size = 14, .id_extra = 2000 + i });
    ui.caption(layer.name, .{ .x = 48, .y = y, .w = 108, .h = row_height }, .{ .color = theme.text, .secondary = theme.text, .size = 15, .align_x = 0, .id_extra = 3000 + i });
    const duplicate = try std.fmt.allocPrint(arena, "layer.duplicate.{d}", .{layer.id});
    const icons = ui.control_icons;
    if (current) {
        if (ui.iconButton(theme, icons.duplicate, "", duplicate, .{ .x = 158, .y = y + 6, .w = 26, .h = 28 }, false) and requested == null) requested = .duplicate;
        const delete = try std.fmt.allocPrint(arena, "layer.delete.{d}", .{layer.id});
        if (ui.iconButton(theme, icons.remove, "", delete, .{ .x = 186, .y = y + 6, .w = 26, .h = 28 }, false) and requested == null) requested = .delete;
    }
    return requested;
}
