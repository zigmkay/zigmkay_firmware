//! Combo edits of the keyboard canvas and its selection bar. Each one commits
//! a single undoable document edit; a combo's tap and hold go through the key
//! editor's session instead (see `inspector_session`).
const std = @import("std");
const p = @import("project");
const Model = @import("model.zig").Model;
const NewVariable = @import("timing_input.zig").NewVariable;

pub const Edit = union(enum) {
    /// Selects the combo; its tap and hold open in the key editor.
    select: usize,
    /// A new combo of two keys on the shown layer, without an action yet.
    create: [2]usize,
    /// New trigger keys.
    keys: struct { index: usize, keys: [2]usize },
    /// Moves the combo to another layer; the canvas follows it there.
    layer: struct { index: usize, layer: p.LayerId },
    /// A number or a variable; `created` is a new variable to bind.
    timeout: struct { index: usize, timing: p.Timing, created: ?NewVariable = null },
    /// Drags the keycap; null anchors it on the gap between its keys again.
    move: struct { index: usize, cap: ?p.ComboCap },
    delete: usize,
};

/// The timeout a new combo starts with: the layout's `combo_timeout`
/// variable where it has one.
pub fn defaultTimeout(doc: p.Document) p.Timing {
    return p.variables.default(doc, .combo_timeout) orelse .{ .ms = 30 };
}

/// The key indexes of combo `index`, or null when a key is gone.
pub fn keys(doc: p.Document, index: usize) ?[2]usize {
    if (index >= doc.combos.len) return null;
    const combo = doc.combos[index];
    return .{
        p.keyIndex(doc, combo.key_ids[0]) catch return null,
        p.keyIndex(doc, combo.key_ids[1]) catch return null,
    };
}

fn layerIndex(doc: p.Document, id: p.LayerId) ?usize {
    for (doc.layers, 0..) |layer, index| if (layer.id == id) return index;
    return null;
}

pub fn dispatch(model: *Model, edit: Edit) !void {
    const doc = model.document();
    switch (edit) {
        .select => |index| {
            if (index >= doc.combos.len) return error.InvalidCombo;
            model.selectCombo(index);
            return;
        },
        .create => |pair| {
            if (pair[0] >= doc.key_ids.len or pair[1] >= doc.key_ids.len or pair[0] == pair[1]) return error.InvalidCombo;
            if (doc.combos.len >= p.Limits.combos) return error.InvalidCombo;
            const combos = try model.gpa.alloc(p.Combo, doc.combos.len + 1);
            defer model.gpa.free(combos);
            @memcpy(combos[0..doc.combos.len], doc.combos);
            const timeout = defaultTimeout(doc);
            combos[doc.combos.len] = .{
                .key_ids = .{ doc.key_ids[pair[0]], doc.key_ids[pair[1]] },
                .layer_id = doc.layers[model.layer].id,
                .timeout = .{ .ms = timeout.ms },
                .timeout_variable = timeout.variable,
                .action = .none,
            };
            try model.setCombos(combos);
            model.selectCombo(doc.combos.len);
            return;
        },
        .delete => |index| {
            if (index >= doc.combos.len) return error.InvalidCombo;
            const combos = try model.gpa.alloc(p.Combo, doc.combos.len - 1);
            defer model.gpa.free(combos);
            @memcpy(combos[0..index], doc.combos[0..index]);
            @memcpy(combos[index..], doc.combos[index + 1 ..]);
            try model.setCombos(combos);
            model.combo = null;
            return;
        },
        else => {},
    }
    const index = switch (edit) {
        inline .keys, .layer, .timeout, .move => |value| value.index,
        else => unreachable,
    };
    if (index >= doc.combos.len) return error.InvalidCombo;
    const combos = try model.gpa.dupe(p.Combo, doc.combos);
    defer model.gpa.free(combos);
    const combo = &combos[index];
    var next = doc;
    next.combos = combos;
    var variables: [p.Limits.variables]p.Variable = undefined;
    // Owns the new variable's name until the document is committed.
    var created: NewVariable = undefined;
    var shown: ?usize = null;
    switch (edit) {
        .keys => |value| {
            const pair = value.keys;
            if (pair[0] >= doc.key_ids.len or pair[1] >= doc.key_ids.len or pair[0] == pair[1]) return error.InvalidCombo;
            combo.key_ids = .{ doc.key_ids[pair[0]], doc.key_ids[pair[1]] };
        },
        .layer => |value| {
            shown = layerIndex(doc, value.layer) orelse return error.InvalidLayer;
            combo.layer_id = value.layer;
        },
        .timeout => |value| {
            var timing = value.timing;
            if (value.created) |new| {
                created = new;
                const name = created.nameSlice();
                if (!p.variables.nameValid(name) or created.ms == 0) return error.InvalidVariable;
                if (p.variables.findName(doc, name) != null) return error.DuplicateVariable;
                if (doc.variables.len >= p.Limits.variables) return error.TooManyVariables;
                @memcpy(variables[0..doc.variables.len], doc.variables);
                const id = p.variables.nextId(doc);
                variables[doc.variables.len] = .{ .id = id, .name = name, .ms = created.ms };
                next.variables = variables[0 .. doc.variables.len + 1];
                timing = .{ .ms = created.ms, .variable = id };
            }
            combo.timeout = .{ .ms = timing.ms };
            combo.timeout_variable = timing.variable;
        },
        .move => |value| combo.cap = value.cap,
        else => unreachable,
    }
    try model.setDocument(next);
    if (shown) |layer| model.layer = layer;
    model.selectCombo(index);
}

fn fixture() !Model {
    var loaded = try p.profiles.create(std.testing.allocator, .eurkey);
    defer loaded.deinit();
    return Model.init(std.testing.allocator, p.profiles.board, loaded.snapshot);
}

test "creating, editing and deleting a combo are single undoable edits" {
    const t = std.testing;
    var model = try fixture();
    defer model.deinit();
    const before = model.document().combos.len;
    const undo = model.undo_stack.items.len;
    try dispatch(&model, .{ .create = .{ 3, 4 } });
    const index = before;
    try t.expectEqual(before + 1, model.document().combos.len);
    try t.expectEqual(@as(?usize, index), model.selectedCombo());
    const created = model.document().combos[index];
    try t.expect(created.action == .none);
    try t.expectEqual(model.document().layers[0].id, created.layer_id);
    try t.expectEqual(@as(?p.ComboCap, null), created.cap);
    try t.expectEqual(undo + 1, model.undo_stack.items.len);
    // The same pair on the same layer is refused.
    try t.expectError(error.DuplicateCombo, dispatch(&model, .{ .create = .{ 4, 3 } }));
    try t.expectError(error.InvalidCombo, dispatch(&model, .{ .create = .{ 4, 4 } }));

    try dispatch(&model, .{ .move = .{ .index = index, .cap = .{ .x = 250, .y = 400 } } });
    try t.expectEqual(@as(?p.ComboCap, .{ .x = 250, .y = 400 }), model.document().combos[index].cap);
    try dispatch(&model, .{ .keys = .{ .index = index, .keys = .{ 5, 6 } } });
    try t.expectEqual(@as(?[2]usize, .{ 5, 6 }), keys(model.document(), index));
    try dispatch(&model, .{ .timeout = .{ .index = index, .timing = .{ .ms = 55 } } });
    try t.expectEqual(@as(u16, 55), model.document().combos[index].timeout.ms);
    try dispatch(&model, .{ .timeout = .{ .index = index, .timing = .{ .ms = 0 }, .created = .init("chord_window", 45) } });
    const variable = p.variables.findName(model.document(), "chord_window").?;
    try t.expectEqual(@as(?p.VariableId, variable.id), model.document().combos[index].timeout_variable);
    try t.expectEqual(@as(u16, 45), model.document().combos[index].timeout.ms);

    // Moving the combo to another layer shows that layer.
    const target = model.document().layers[2].id;
    try dispatch(&model, .{ .layer = .{ .index = index, .layer = target } });
    try t.expectEqual(@as(usize, 2), model.layer);
    try t.expectEqual(@as(?usize, index), model.selectedCombo());
    try t.expectEqual(undo + 6, model.undo_stack.items.len);

    try dispatch(&model, .{ .delete = index });
    try t.expectEqual(before, model.document().combos.len);
    try t.expectEqual(@as(?usize, null), model.selectedCombo());
    try model.undo();
    try t.expectEqual(before + 1, model.document().combos.len);
    try t.expectEqual(@as(?usize, null), model.combo);
}

test "a selected combo ends with a key selection or on another layer" {
    const t = std.testing;
    var model = try fixture();
    defer model.deinit();
    try dispatch(&model, .{ .create = .{ 3, 4 } });
    const index = model.selectedCombo().?;
    model.layer = 1;
    try t.expectEqual(@as(?usize, null), model.selectedCombo());
    model.layer = 0;
    try t.expectEqual(@as(?usize, index), model.selectedCombo());
    model.select(7, false);
    try t.expectEqual(@as(?usize, null), model.selectedCombo());
}
