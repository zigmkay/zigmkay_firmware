//! Variable operations of the sidebar. Each binds the rendered document and
//! commits one undoable edit; renaming and value changes reach every use.
const std = @import("std");
const p = @import("project");
const Model = @import("model.zig").Model;
const variables = p.variables;

pub const Kind = enum {
    /// A new variable with `name` and `ms`.
    add,
    rename,
    set_value,
    /// Deletes the variable; its uses keep its number.
    delete,
    /// Adds the base variables the layout lacks.
    add_base,
};

pub const Action = struct {
    snapshot: [32]u8,
    kind: Kind,
    target: p.VariableId = 0,
    name: [p.Limits.variable_name_bytes + 1]u8 = @splat(0),
    ms: u16 = 0,

    pub fn nameSlice(self: *const Action) []const u8 {
        return std.mem.sliceTo(&self.name, 0);
    }
};

pub fn capture(model: *const Model, kind: Kind, target: p.VariableId, name: []const u8, ms: u16) !Action {
    if (name.len > p.Limits.variable_name_bytes) return error.InvalidVariable;
    var result: Action = .{ .snapshot = try model.id(), .kind = kind, .target = target, .ms = ms };
    @memcpy(result.name[0..name.len], name);
    return result;
}

/// Checks an action against the current document without changing it.
pub fn validate(model: *const Model, action: Action) !void {
    if (!std.mem.eql(u8, &action.snapshot, &(try model.id()))) return error.StaleVariableAction;
    const doc = model.document();
    switch (action.kind) {
        .add => {
            if (!variables.nameValid(action.nameSlice()) or action.ms == 0) return error.InvalidVariable;
            if (variables.findName(doc, action.nameSlice()) != null) return error.DuplicateVariable;
        },
        .rename => {
            _ = variables.find(doc, action.target) orelse return error.UnknownVariable;
            if (!variables.nameValid(action.nameSlice())) return error.InvalidVariable;
        },
        .set_value => {
            _ = variables.find(doc, action.target) orelse return error.UnknownVariable;
            if (action.ms == 0 or action.ms > variables.max_ms) return error.InvalidVariable;
        },
        .delete => _ = variables.find(doc, action.target) orelse return error.UnknownVariable,
        .add_base => {},
    }
}

pub fn dispatch(model: *Model, action: Action) !void {
    try validate(model, action);
    var arena: std.heap.ArenaAllocator = .init(model.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const doc = model.document();
    const next = switch (action.kind) {
        .add => (try variables.add(a, doc, action.nameSlice(), action.ms))[0],
        .rename => try variables.rename(a, doc, action.target, action.nameSlice()),
        .set_value => try variables.setValue(a, doc, action.target, action.ms),
        .delete => try variables.remove(a, doc, action.target),
        .add_base => try variables.withBase(a, doc),
    };
    try model.setDocument(next);
}

/// A name for a new variable that no other variable has: `name`, then
/// `name_2`, `name_3` and so on.
pub fn freshName(doc: p.Document, name: []const u8, buffer: []u8) []const u8 {
    if (variables.findName(doc, name) == null) return name;
    var suffix: usize = 2;
    while (suffix < 1000) : (suffix += 1) {
        const candidate = std.fmt.bufPrint(buffer, "{s}_{d}", .{ name, suffix }) catch return name;
        if (variables.findName(doc, candidate) == null) return candidate;
    }
    return name;
}

test "variable edits are single undoable commits that reach every use" {
    const t = std.testing;
    var initial = try p.profiles.create(t.allocator, .eurkey);
    defer initial.deinit();
    var model = try Model.init(t.allocator, p.profiles.board, initial.snapshot);
    defer model.deinit();
    const original = try model.id();
    try dispatch(&model, try capture(&model, .add_base, 0, "", 0));
    const term = variables.findName(model.document(), "tapping_term").?;
    const before = variables.uses(model.document(), term.id);
    try t.expect(before.fields > 0);
    try dispatch(&model, try capture(&model, .set_value, term.id, "", term.ms + 25));
    var checked: usize = 0;
    for (model.document().layers) |layer| for (layer.actions) |slot| if (slot) |action| if (action == .tap_hold) {
        if (action.tap_hold.tapping_term_variable == term.id) {
            try t.expectEqual(term.ms + 25, action.tap_hold.tapping_term.ms);
            checked += 1;
        }
    };
    try t.expect(checked > 0);
    try dispatch(&model, try capture(&model, .rename, term.id, "fast_hold", 0));
    try t.expectEqual(before, variables.uses(model.document(), term.id));
    try t.expectError(error.StaleVariableAction, dispatch(&model, .{ .snapshot = original, .kind = .delete, .target = term.id }));
    try dispatch(&model, try capture(&model, .delete, term.id, "", 0));
    try t.expectEqual(variables.Uses{}, variables.uses(model.document(), term.id));
    try t.expectError(error.UnknownVariable, dispatch(&model, try capture(&model, .delete, term.id, "", 0)));
    for (0..4) |_| try model.undo();
    try t.expectEqual(original, try model.id());
    try model.redo();
    try t.expect(variables.findName(model.document(), "tapping_term") != null);
    var buffer: [40]u8 = undefined;
    try t.expectEqualStrings("tapping_term_2", freshName(model.document(), "tapping_term", &buffer));
    try t.expectEqualStrings("gaming", freshName(model.document(), "gaming", &buffer));
}

test "a copied key pastes after its variable changes or goes" {
    const t = std.testing;
    var initial = try p.profiles.create(t.allocator, .eurkey);
    defer initial.deinit();
    var model = try Model.init(t.allocator, p.profiles.board, initial.snapshot);
    defer model.deinit();
    try dispatch(&model, try capture(&model, .add_base, 0, "", 0));
    const term = variables.findName(model.document(), "tapping_term").?;
    const source = for (model.document().layers[0].actions, 0..) |slot, index| {
        if (slot) |action| if (action == .tap_hold and action.tap_hold.tapping_term_variable == term.id) break index;
    } else return error.NoBoundKey;
    model.select(source, false);
    model.copy();
    try dispatch(&model, try capture(&model, .set_value, term.id, "", term.ms + 40));
    const target = (source + 1) % model.document().key_ids.len;
    model.select(target, false);
    try model.paste();
    const pasted = model.document().layers[0].actions[target].?.tap_hold;
    try t.expectEqual(term.ms + 40, pasted.tapping_term.ms);
    try t.expectEqual(@as(?p.VariableId, term.id), pasted.tapping_term_variable);
    try dispatch(&model, try capture(&model, .delete, term.id, "", 0));
    try model.paste();
    try t.expectEqual(@as(?p.VariableId, null), model.document().layers[0].actions[target].?.tap_hold.tapping_term_variable);
}
