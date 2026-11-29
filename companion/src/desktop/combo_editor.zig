//! Stable-key/layer combo drafts; explicit bound save/delete owns one commit.
//! Opening selects the first combo; only `new` starts an unsaved combo, and
//! nothing reaches the document before Save.
const std = @import("std");
const p = @import("project");
const Model = @import("model.zig").Model;
const Draft = @import("action_form.zig").Draft;
pub const Kind = enum { save, delete };

pub const Action = struct {
    snapshot: [32]u8,
    index: ?usize,
    creating: bool,
    keys: [2]usize,
    layer: usize,
    timeout: u16,
    timeout_variable: ?p.VariableId,
    draft: Draft,
    created: [max_created]Created,
    kind: Kind,
};

/// The sheet's timing fields: the timeout and up to two timings of the action.
pub const max_created = 3;

/// A variable created from a field of the sheet. It reaches the document
/// with the combo on Save.
pub const Created = struct {
    id: p.VariableId = 0,
    name: [p.Limits.variable_name_bytes + 1]u8 = @splat(0),
    ms: u16 = 0,

    pub fn nameSlice(self: *const Created) []const u8 {
        return std.mem.sliceTo(&self.name, 0);
    }
};

pub const Session = struct {
    snapshot: [32]u8,
    index: ?usize = null,
    /// An unsaved new combo is edited. Without it and without `index`, no
    /// combo is selected and the sheet shows its empty state.
    creating: bool = false,
    keys: [2]usize = .{ 0, 1 },
    layer: usize = 0,
    timeout: u16 = 30,
    timeout_variable: ?p.VariableId = null,
    draft: Draft = .{ .mode = 2, .tap = .{ .key_press = .{ .tap_keycode = 4 } } },
    /// The timeout and timings a new combo starts with.
    defaults: Draft = .{},
    default_timeout: p.Timing = .{ .ms = 30 },
    /// Variables created from the sheet's fields, waiting for Save.
    created: [max_created]Created = @splat(.{}),

    pub fn init(model: *const Model) !Session {
        if (model.document().key_ids.len < 2) return error.ComboNeedsTwoKeys;
        var session: Session = .{ .snapshot = try model.id() };
        session.loadDefaults(model.document());
        try session.select(model, 0);
        return session;
    }

    fn loadDefaults(self: *Session, doc: p.Document) void {
        self.defaults = .{};
        self.defaults.bindUnused(doc);
        self.default_timeout = p.variables.default(doc, .combo_timeout) orelse .{ .ms = 30 };
    }

    /// The document's variables and the ones created from the sheet, for
    /// fields that pick one.
    pub fn variables(self: *const Session, doc: p.Document, buffer: []p.Variable) []const p.Variable {
        var count = @min(doc.variables.len, buffer.len);
        @memcpy(buffer[0..count], doc.variables[0..count]);
        for (&self.created) |*created| if (created.id != 0 and count < buffer.len) {
            buffer[count] = .{ .id = created.id, .name = created.nameSlice(), .ms = created.ms };
            count += 1;
        };
        return buffer[0..count];
    }

    fn hasCreated(self: *const Session) bool {
        for (self.created) |created| if (created.id != 0) return true;
        return false;
    }

    /// The id the next variable created from the sheet gets, or null when
    /// the sheet holds as many as it has fields.
    pub fn nextVariable(self: *const Session, doc: p.Document) ?p.VariableId {
        var next = p.variables.nextId(doc);
        var free = false;
        for (self.created) |created| {
            if (created.id == 0) free = true else next = @max(next, created.id +| 1);
        }
        return if (free) next else null;
    }

    /// Creates a variable from a field of the sheet. Returns the binding.
    pub fn createVariable(self: *Session, doc: p.Document, name: []const u8, ms: u16) !p.Timing {
        const id = self.nextVariable(doc) orelse return error.TooManyVariables;
        if (!p.variables.nameValid(name) or ms == 0) return error.InvalidVariable;
        var list: [p.Limits.variables + max_created]p.Variable = undefined;
        const known = self.variables(doc, &list);
        for (known) |variable| if (std.mem.eql(u8, variable.name, name)) return error.DuplicateVariable;
        if (known.len >= p.Limits.variables) return error.TooManyVariables;
        for (&self.created) |*slot| if (slot.id == 0) {
            slot.* = .{ .id = id, .ms = ms };
            @memcpy(slot.name[0..name.len], name);
            break;
        };
        return .{ .ms = ms, .variable = id };
    }

    /// Picks combo `index`, or the last one before it; selects nothing when
    /// no combo exists or the combo names a key or layer that is gone.
    fn select(self: *Session, model: *const Model, index: usize) !void {
        const count = model.document().combos.len;
        if (count == 0) return;
        self.pick(model, @min(index, count - 1)) catch |err| switch (err) {
            error.InvalidCombo => {},
            else => return err,
        };
    }

    pub fn selected(self: Session) bool {
        return self.index != null or self.creating;
    }

    pub fn fresh(self: Session, model: *const Model) !bool {
        const actual = try model.id();
        return std.mem.eql(u8, &actual, &self.snapshot);
    }

    pub fn pick(self: *Session, model: *const Model, index: usize) !void {
        if (!try self.fresh(model)) return error.StaleComboAction;
        const doc = model.document();
        if (index >= doc.combos.len) return error.InvalidCombo;
        const combo = doc.combos[index];
        var keys: [2]?usize = .{ null, null };
        for (doc.key_ids, 0..) |id, i| for (combo.key_ids, 0..) |key, slot| {
            if (std.mem.eql(u8, id, key)) keys[slot] = i;
        };
        var layer: ?usize = null;
        for (doc.layers, 0..) |entry, i| if (entry.id == combo.layer_id) {
            layer = i;
            break;
        };
        const first = keys[0] orelse return error.InvalidCombo;
        const second = keys[1] orelse return error.InvalidCombo;
        const layer_index = layer orelse return error.InvalidCombo;
        self.index = index;
        self.creating = false;
        self.keys = .{ first, second };
        self.layer = layer_index;
        self.timeout = combo.timeout.ms;
        self.timeout_variable = combo.timeout_variable;
        self.draft = Draft.from(combo.action);
        self.draft.bindUnused(doc);
        self.created = @splat(.{});
    }

    /// Starts an unsaved combo on the current layer.
    pub fn new(self: *Session) void {
        var draft: Draft = self.defaults;
        draft.mode = 2;
        draft.tap = .{ .key_press = .{ .tap_keycode = 4 } };
        self.* = .{
            .snapshot = self.snapshot,
            .layer = self.layer,
            .creating = true,
            .timeout = self.default_timeout.ms,
            .timeout_variable = self.default_timeout.variable,
            .draft = draft,
            .defaults = self.defaults,
            .default_timeout = self.default_timeout,
        };
    }

    pub fn action(self: Session, kind: Kind) Action {
        return .{
            .snapshot = self.snapshot,
            .index = self.index,
            .creating = self.creating,
            .keys = self.keys,
            .layer = self.layer,
            .timeout = self.timeout,
            .timeout_variable = self.timeout_variable,
            .draft = self.draft,
            .created = self.created,
            .kind = kind,
        };
    }

    pub fn dispatch(self: *Session, model: *Model, rendered: Action) !void {
        if (!std.meta.eql(rendered, self.action(rendered.kind)) or
            !try self.fresh(model)) return error.StaleComboAction;
        if (!self.selected()) return error.InvalidCombo;
        try self.draft.validate();
        const doc = model.document();
        if (self.index) |index| if (index >= doc.combos.len) return error.InvalidCombo;
        const count = switch (rendered.kind) {
            .save => doc.combos.len + @intFromBool(self.index == null),
            .delete => if (self.index != null) doc.combos.len - 1 else return error.InvalidCombo,
        };
        if (count > p.Limits.combos) return error.InvalidCombo;
        const combos = try model.gpa.alloc(p.Combo, count);
        defer model.gpa.free(combos);
        var next_index: ?usize = null;
        switch (rendered.kind) {
            .save => {
                if (self.layer >= doc.layers.len or
                    self.keys[0] >= doc.key_ids.len or
                    self.keys[1] >= doc.key_ids.len or
                    self.keys[0] == self.keys[1]) return error.InvalidCombo;
                @memcpy(combos[0..doc.combos.len], doc.combos);
                const index = self.index orelse doc.combos.len;
                combos[index] = .{
                    .key_ids = .{ doc.key_ids[self.keys[0]], doc.key_ids[self.keys[1]] },
                    .layer_id = doc.layers[self.layer].id,
                    .timeout = .{ .ms = self.timeout },
                    .timeout_variable = self.timeout_variable,
                    .action = self.draft.action() orelse return error.ComboCannotBeTransparent,
                };
                next_index = index;
            },
            .delete => {
                const index = self.index.?;
                @memcpy(combos[0..index], doc.combos[0..index]);
                @memcpy(combos[index..], doc.combos[index + 1 ..]);
            },
        }
        var snapshot = model.current.snapshot;
        snapshot.document.combos = combos;
        var list: [p.Limits.variables + max_created]p.Variable = undefined;
        if (rendered.kind == .save and self.hasCreated())
            snapshot.document.variables = self.variables(doc, &list);
        const next_digest = try p.snapshot.projectDigest(model.gpa, snapshot, model.board);
        try model.setDocument(snapshot.document);
        self.snapshot = next_digest;
        self.created = @splat(.{});
        self.loadDefaults(model.document());
        self.index = next_index;
        self.creating = false;
        // A deleted combo hands the selection to its successor, else its predecessor.
        if (rendered.kind == .delete) try self.select(model, rendered.index.?);
    }
};

test "the sheet keeps a variable per field until Save" {
    const t = std.testing;
    var initial = try p.profiles.create(t.allocator, .eurkey);
    defer initial.deinit();
    var model = try Model.init(t.allocator, p.profiles.board, initial.snapshot);
    defer model.deinit();
    const editor = @import("variable_editor.zig");
    try editor.dispatch(&model, try editor.capture(&model, .add_base, 0, "", 0));
    var session = try Session.init(&model);
    session.new();
    const doc = model.document();
    const timeout = try session.createVariable(doc, "slow_combo", 60);
    session.timeout = timeout.ms;
    session.timeout_variable = timeout.variable;
    const delay = try session.createVariable(doc, "combo_delay", 400);
    try t.expect(delay.variable.? != timeout.variable.?);
    try t.expectError(error.DuplicateVariable, session.createVariable(doc, "combo_delay", 10));
    _ = try session.createVariable(doc, "combo_repeat", 25);
    try t.expectEqual(@as(?p.VariableId, null), session.nextVariable(doc));
    try t.expectError(error.TooManyVariables, session.createVariable(doc, "one_more", 10));
    const before = doc.variables.len;
    try session.dispatch(&model, session.action(.save));
    const saved = model.document();
    try t.expectEqual(before + 3, saved.variables.len);
    try t.expectEqual(@as(u16, 60), p.variables.findName(saved, "slow_combo").?.ms);
    try t.expectEqual(timeout.variable, saved.combos[saved.combos.len - 1].timeout_variable);
    try t.expect(p.variables.findName(saved, "combo_delay") != null);
}
