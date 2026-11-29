//! Named timing values of a layout. A timing field bound to a variable keeps
//! the variable's id next to its own number, and both always agree: every
//! edit of a variable rewrites the numbers of its uses in the same document.
//! Lowering, identity and labels therefore read the number and never resolve
//! a name, and only the generated keymap source spells the variable out.
const std = @import("std");
const p = @import("root.zig");

/// The four kinds of timing field a variable can stand for.
pub const Kind = enum { tapping_term, autofire_delay, autofire_repeat, combo_timeout };

pub const Base = struct { kind: Kind, name: []const u8, ms: u16 };

/// The variables new layouts start with. A field of each kind binds to its
/// base variable by default.
pub const base = [_]Base{
    .{ .kind = .tapping_term, .name = "tapping_term", .ms = 200 },
    .{ .kind = .autofire_delay, .name = "autofire_delay", .ms = 300 },
    .{ .kind = .autofire_repeat, .name = "autofire_repeat", .ms = 50 },
    .{ .kind = .combo_timeout, .name = "combo_timeout", .ms = 30 },
};

pub fn baseOf(kind: Kind) Base {
    return base[@backingInt(kind)];
}

/// True for the name of a base variable.
pub fn isBaseName(name: []const u8) bool {
    for (base) |entry| if (std.mem.eql(u8, entry.name, name)) return true;
    return false;
}

/// Variables become Zig declarations in the generated keymap, so a name is a
/// plain Zig identifier that is neither a keyword nor a primitive type.
pub fn nameValid(name: []const u8) bool {
    if (name.len == 0 or name.len > p.Limits.variable_name_bytes) return false;
    if (std.mem.eql(u8, name, "_")) return false;
    for (name, 0..) |byte, index| {
        const ok = std.ascii.isAlphabetic(byte) or byte == '_' or (index != 0 and std.ascii.isDigit(byte));
        if (!ok) return false;
    }
    if (std.zig.Token.getKeyword(name) != null) return false;
    if (std.zig.primitives.isPrimitive(name)) return false;
    return true;
}

/// The highest value a timing field accepts in the editor.
pub const max_ms: u16 = 10000;

pub fn find(doc: p.Document, id: p.VariableId) ?p.Variable {
    for (doc.variables) |variable| if (variable.id == id) return variable;
    return null;
}

pub fn findName(doc: p.Document, name: []const u8) ?p.Variable {
    for (doc.variables) |variable| if (std.mem.eql(u8, variable.name, name)) return variable;
    return null;
}

/// The base variable of `kind` as a binding, when the layout has it.
pub fn default(doc: p.Document, kind: Kind) ?p.Timing {
    const variable = findName(doc, baseOf(kind).name) orelse return null;
    return .{ .ms = variable.ms, .variable = variable.id };
}

pub fn nextId(doc: p.Document) p.VariableId {
    var highest: p.VariableId = 0;
    for (doc.variables) |variable| highest = @max(highest, variable.id);
    return highest +| 1;
}

pub fn validate(doc: p.Document) p.ValidationError!void {
    if (doc.variables.len > p.Limits.variables) return error.InvalidVariable;
    for (doc.variables, 0..) |variable, index| {
        if (variable.id == 0 or variable.ms == 0 or !nameValid(variable.name)) return error.InvalidVariable;
        for (doc.variables[0..index]) |earlier| {
            if (earlier.id == variable.id or std.mem.eql(u8, earlier.name, variable.name)) return error.InvalidVariable;
        }
    }
}

/// A bound field names an existing variable and carries its number.
pub fn checkBinding(doc: p.Document, variable: ?p.VariableId, ms: u16) p.ValidationError!void {
    const id = variable orelse return;
    const found = find(doc, id) orelse return error.InvalidVariable;
    if (found.ms != ms) return error.InvalidVariable;
}

// Reading the uses of a variable ------------------------------------------------

/// Where a timing field lives.
pub const Place = union(enum) {
    key: struct { layer: usize, key: usize },
    combo: usize,
};

pub const Field = struct { kind: Kind, ms: u16, variable: ?p.VariableId, place: Place };

/// The timing fields of one action, at most two.
pub fn actionFields(action: p.Action, place: Place, out: *[2]Field) []const Field {
    switch (action) {
        .tap_hold => |th| {
            out[0] = .{ .kind = .tapping_term, .ms = th.tapping_term.ms, .variable = th.tapping_term_variable, .place = place };
            return out[0..1];
        },
        .tap_with_autofire => |fire| {
            out[0] = .{ .kind = .autofire_delay, .ms = fire.initial_delay.ms, .variable = fire.initial_delay_variable, .place = place };
            out[1] = .{ .kind = .autofire_repeat, .ms = fire.repeat_interval.ms, .variable = fire.repeat_interval_variable, .place = place };
            return out[0..2];
        },
        else => return out[0..0],
    }
}

/// Visits every timing field of the document: keys of every layer, then combo
/// timeouts and the timings of combo actions.
pub fn eachField(doc: p.Document, context: anytype, comptime visit: fn (@TypeOf(context), Field) void) void {
    var buffer: [2]Field = undefined;
    for (doc.layers, 0..) |layer, li| for (layer.actions, 0..) |slot, ki| if (slot) |action| {
        for (actionFields(action, .{ .key = .{ .layer = li, .key = ki } }, &buffer)) |field| visit(context, field);
    };
    for (doc.combos, 0..) |combo, ci| {
        visit(context, .{ .kind = .combo_timeout, .ms = combo.timeout.ms, .variable = combo.timeout_variable, .place = .{ .combo = ci } });
        for (actionFields(combo.action, .{ .combo = ci }, &buffer)) |field| visit(context, field);
    }
}

pub const Uses = struct {
    /// Bound fields.
    fields: usize = 0,
    /// Keys, counted once per layer, with at least one bound field.
    keys: usize = 0,
    /// Combos whose timeout or action uses the variable.
    combos: usize = 0,
};

pub fn uses(doc: p.Document, id: p.VariableId) Uses {
    const Counter = struct {
        id: p.VariableId,
        result: Uses = .{},
        last: ?Place = null,

        fn visit(self: *@This(), field: Field) void {
            if (field.variable != self.id) return;
            self.result.fields += 1;
            // Fields of one action arrive one after another.
            if (self.last) |previous| if (std.meta.eql(previous, field.place)) return;
            self.last = field.place;
            switch (field.place) {
                .key => self.result.keys += 1,
                .combo => self.result.combos += 1,
            }
        }
    };
    var counter: Counter = .{ .id = id };
    eachField(doc, &counter, Counter.visit);
    return counter.result;
}

/// Marks the keys of layer `layer` that use variable `id`.
pub fn keysUsing(doc: p.Document, layer: usize, id: p.VariableId, out: []bool) void {
    @memset(out, false);
    if (layer >= doc.layers.len) return;
    var buffer: [2]Field = undefined;
    for (doc.layers[layer].actions, 0..) |slot, ki| if (slot) |action| {
        if (ki >= out.len) break;
        for (actionFields(action, .{ .key = .{ .layer = layer, .key = ki } }, &buffer)) |field| {
            if (field.variable == id) out[ki] = true;
        }
    };
}

// Editing ------------------------------------------------------------------------

/// A copy of a document whose layers, actions and combos can be changed. It
/// borrows everything else from the original and allocates from `a`.
const Editable = struct {
    doc: p.Document,
    layers: []p.Layer,
    combos: []p.Combo,

    fn init(a: std.mem.Allocator, doc: p.Document) !Editable {
        const layers = try a.dupe(p.Layer, doc.layers);
        for (layers) |*layer| layer.actions = try a.dupe(?p.Action, layer.actions);
        const combos = try a.dupe(p.Combo, doc.combos);
        var copy = doc;
        copy.layers = layers;
        copy.combos = combos;
        return .{ .doc = copy, .layers = layers, .combos = combos };
    }

    /// Calls `visit(context, kind, ms, variable)` with every timing field.
    fn each(self: *Editable, context: anytype, comptime visit: fn (@TypeOf(context), Kind, *u16, *?p.VariableId) void) void {
        for (self.layers) |layer| for (@constCast(layer.actions)) |*slot| if (slot.*) |*action| eachIn(action, context, visit);
        for (self.combos) |*combo| {
            visit(context, .combo_timeout, &combo.timeout.ms, &combo.timeout_variable);
            eachIn(&combo.action, context, visit);
        }
    }

    fn eachIn(action: *p.Action, context: anytype, comptime visit: fn (@TypeOf(context), Kind, *u16, *?p.VariableId) void) void {
        switch (action.*) {
            .tap_hold => |*th| visit(context, .tapping_term, &th.tapping_term.ms, &th.tapping_term_variable),
            .tap_with_autofire => |*fire| {
                visit(context, .autofire_delay, &fire.initial_delay.ms, &fire.initial_delay_variable);
                visit(context, .autofire_repeat, &fire.repeat_interval.ms, &fire.repeat_interval_variable);
            },
            else => {},
        }
    }
};

/// Adds a variable. Returns the document and the new variable's id.
pub fn add(a: std.mem.Allocator, doc: p.Document, name: []const u8, ms: u16) !struct { p.Document, p.VariableId } {
    if (!nameValid(name) or ms == 0) return error.InvalidVariable;
    if (findName(doc, name) != null) return error.DuplicateVariable;
    if (doc.variables.len >= p.Limits.variables) return error.TooManyVariables;
    const id = nextId(doc);
    const list = try a.alloc(p.Variable, doc.variables.len + 1);
    @memcpy(list[0..doc.variables.len], doc.variables);
    list[doc.variables.len] = .{ .id = id, .name = try a.dupe(u8, name), .ms = ms };
    var result = doc;
    result.variables = list;
    return .{ result, id };
}

/// Renames a variable. Its uses keep their binding by id.
pub fn rename(a: std.mem.Allocator, doc: p.Document, id: p.VariableId, name: []const u8) !p.Document {
    if (!nameValid(name)) return error.InvalidVariable;
    if (findName(doc, name)) |other| if (other.id != id) return error.DuplicateVariable;
    const list = try a.dupe(p.Variable, doc.variables);
    const target = indexOf(list, id) orelse return error.UnknownVariable;
    list[target].name = try a.dupe(u8, name);
    var result = doc;
    result.variables = list;
    return result;
}

/// Changes a variable's value and the number of every field bound to it.
pub fn setValue(a: std.mem.Allocator, doc: p.Document, id: p.VariableId, ms: u16) !p.Document {
    if (ms == 0) return error.InvalidVariable;
    const list = try a.dupe(p.Variable, doc.variables);
    const target = indexOf(list, id) orelse return error.UnknownVariable;
    list[target].ms = ms;
    var editable = try Editable.init(a, doc);
    const Update = struct {
        id: p.VariableId,
        ms: u16,
        fn visit(self: @This(), _: Kind, value: *u16, variable: *?p.VariableId) void {
            if (variable.* == self.id) value.* = self.ms;
        }
    };
    editable.each(Update{ .id = id, .ms = ms }, Update.visit);
    var result = editable.doc;
    result.variables = list;
    return result;
}

/// Deletes a variable. Every field bound to it keeps the variable's current
/// number as a plain value.
pub fn remove(a: std.mem.Allocator, doc: p.Document, id: p.VariableId) !p.Document {
    const target = indexOf(doc.variables, id) orelse return error.UnknownVariable;
    const list = try a.alloc(p.Variable, doc.variables.len - 1);
    @memcpy(list[0..target], doc.variables[0..target]);
    @memcpy(list[target..], doc.variables[target + 1 ..]);
    var editable = try Editable.init(a, doc);
    const Unbind = struct {
        id: p.VariableId,
        fn visit(self: @This(), _: Kind, _: *u16, variable: *?p.VariableId) void {
            if (variable.* == self.id) variable.* = null;
        }
    };
    editable.each(Unbind{ .id = id }, Unbind.visit);
    var result = editable.doc;
    result.variables = list;
    return result;
}

/// Adds the base variables a layout lacks. Each takes the most common plain
/// value of its kind, or its default when no field has one, and every plain
/// field of that kind with that value binds to it.
pub fn withBase(a: std.mem.Allocator, doc: p.Document) !p.Document {
    var result = doc;
    var editable: ?Editable = null;
    for (base) |entry| {
        if (findName(result, entry.name) != null) continue;
        const ms = mostCommon(result, entry.kind) orelse entry.ms;
        result, const id = try add(a, result, entry.name, ms);
        if (editable == null) editable = try Editable.init(a, result);
        editable.?.doc.variables = result.variables;
        const Bind = struct {
            kind: Kind,
            ms: u16,
            id: p.VariableId,
            fn visit(self: @This(), kind: Kind, value: *u16, variable: *?p.VariableId) void {
                if (kind == self.kind and variable.* == null and value.* == self.ms) variable.* = self.id;
            }
        };
        editable.?.each(Bind{ .kind = entry.kind, .ms = ms, .id = id }, Bind.visit);
        result = editable.?.doc;
    }
    return result;
}

/// The most common plain value of `kind`; ties go to the smaller value.
fn mostCommon(doc: p.Document, kind: Kind) ?u16 {
    const Tally = struct {
        kind: Kind,
        values: [32]u16 = undefined,
        counts: [32]usize = undefined,
        len: usize = 0,

        fn visit(self: *@This(), field: Field) void {
            if (field.kind != self.kind or field.variable != null) return;
            for (self.values[0..self.len], 0..) |value, index| if (value == field.ms) {
                self.counts[index] += 1;
                return;
            };
            if (self.len == self.values.len) return;
            self.values[self.len] = field.ms;
            self.counts[self.len] = 1;
            self.len += 1;
        }
    };
    var tally: Tally = .{ .kind = kind };
    eachField(doc, &tally, Tally.visit);
    var best: ?usize = null;
    for (0..tally.len) |index| {
        if (best) |b| {
            if (tally.counts[index] < tally.counts[b]) continue;
            if (tally.counts[index] == tally.counts[b] and tally.values[index] > tally.values[b]) continue;
        }
        best = index;
    }
    return if (best) |index| tally.values[index] else null;
}

fn indexOf(list: []const p.Variable, id: p.VariableId) ?usize {
    for (list, 0..) |variable, index| if (variable.id == id) return index;
    return null;
}

// Tests ----------------------------------------------------------------------------

const testing = std.testing;

fn fixture() p.Document {
    const S = struct {
        const keys = [_][]const u8{ "a", "b", "c" };
        const base_layer = [_]?p.Action{
            .{ .tap_hold = .{ .tap = .{}, .hold = .{ .layer_id = 2 }, .tapping_term = .{ .ms = 180 } } },
            .{ .tap_hold = .{ .tap = .{}, .hold = .{ .layer_id = 2 }, .tapping_term = .{ .ms = 180 } } },
            .{ .tap_with_autofire = .{ .tap = .{}, .initial_delay = .{ .ms = 250 }, .repeat_interval = .{ .ms = 40 } } },
        };
        const upper = [_]?p.Action{
            .{ .tap_hold = .{ .tap = .{}, .hold = .{}, .tapping_term = .{ .ms = 220 } } },
            null,
            null,
        };
        const layers = [_]p.Layer{
            .{ .id = 1, .name = "Base", .actions = &base_layer },
            .{ .id = 2, .name = "Upper", .actions = &upper },
        };
        const combos = [_]p.Combo{.{ .key_ids = .{ "a", "b" }, .layer_id = 1, .timeout = .{ .ms = 45 }, .action = .none }};
    };
    return .{
        .schema_version = p.schema_version,
        .board_id = "fixture0".*,
        .profile_id = "fixture0".*,
        .physical_layout = "three",
        .name = "Variables",
        .key_ids = &S.keys,
        .layers = &S.layers,
        .combos = &S.combos,
    };
}

test "names are Zig identifiers that are neither keywords nor primitives" {
    try testing.expect(nameValid("tapping_term"));
    try testing.expect(nameValid("_fast2"));
    try testing.expect(nameValid("Gaming"));
    for ([_][]const u8{ "", "_", "2fast", "fast-hold", "fast hold", "const", "u8", "i32", "bool", "type", "while", "abcdefghijklmnopqrstuvwxyz0123456" }) |bad|
        try testing.expect(!nameValid(bad));
}

test "base variables take the most common value and bind matching fields" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const doc = try withBase(a, fixture());
    try testing.expectEqual(@as(usize, 4), doc.variables.len);
    const term = findName(doc, "tapping_term").?;
    try testing.expectEqual(@as(u16, 180), term.ms);
    try testing.expectEqual(@as(?p.VariableId, term.id), doc.layers[0].actions[0].?.tap_hold.tapping_term_variable);
    try testing.expectEqual(@as(?p.VariableId, term.id), doc.layers[0].actions[1].?.tap_hold.tapping_term_variable);
    // 220 ms is not the common value and stays a plain number.
    try testing.expectEqual(@as(?p.VariableId, null), doc.layers[1].actions[0].?.tap_hold.tapping_term_variable);
    try testing.expectEqual(@as(u16, 250), findName(doc, "autofire_delay").?.ms);
    try testing.expectEqual(@as(u16, 40), findName(doc, "autofire_repeat").?.ms);
    const timeout = findName(doc, "combo_timeout").?;
    try testing.expectEqual(@as(u16, 45), timeout.ms);
    try testing.expectEqual(@as(?p.VariableId, timeout.id), doc.combos[0].timeout_variable);
    try validate(doc);
    try testing.expectEqual(Uses{ .fields = 2, .keys = 2, .combos = 0 }, uses(doc, term.id));
    try testing.expectEqual(Uses{ .fields = 1, .keys = 0, .combos = 1 }, uses(doc, timeout.id));
    // The original document is untouched.
    try testing.expectEqual(@as(usize, 0), fixture().variables.len);
    // A second pass adds nothing.
    try testing.expectEqual(@as(usize, 4), (try withBase(a, doc)).variables.len);
}

test "values propagate, renames keep bindings and deletion keeps the numbers" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var doc = try withBase(a, fixture());
    const term = findName(doc, "tapping_term").?.id;
    doc = try setValue(a, doc, term, 150);
    try testing.expectEqual(@as(u16, 150), doc.layers[0].actions[0].?.tap_hold.tapping_term.ms);
    try testing.expectEqual(@as(u16, 150), doc.layers[0].actions[1].?.tap_hold.tapping_term.ms);
    try testing.expectEqual(@as(u16, 220), doc.layers[1].actions[0].?.tap_hold.tapping_term.ms);
    doc = try rename(a, doc, term, "fast_hold");
    try testing.expect(findName(doc, "tapping_term") == null);
    try testing.expectEqual(@as(?p.VariableId, term), doc.layers[0].actions[0].?.tap_hold.tapping_term_variable);
    try testing.expectError(error.DuplicateVariable, rename(a, doc, term, "combo_timeout"));
    try testing.expectError(error.InvalidVariable, rename(a, doc, term, "fast hold"));
    doc, const extra = try add(a, doc, "gaming", 90);
    try testing.expectEqual(@as(p.VariableId, 5), extra);
    try testing.expectError(error.DuplicateVariable, add(a, doc, "gaming", 10));
    doc = try remove(a, doc, term);
    try testing.expect(find(doc, term) == null);
    try testing.expectEqual(@as(?p.VariableId, null), doc.layers[0].actions[0].?.tap_hold.tapping_term_variable);
    try testing.expectEqual(@as(u16, 150), doc.layers[0].actions[0].?.tap_hold.tapping_term.ms);
    try validate(doc);
    var mask: [3]bool = undefined;
    keysUsing(doc, 0, findName(doc, "autofire_delay").?.id, &mask);
    try testing.expectEqualSlices(bool, &.{ false, false, true }, &mask);
}

test "bindings must name a variable and carry its number" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const doc = try withBase(arena.allocator(), fixture());
    const term = findName(doc, "tapping_term").?;
    try checkBinding(doc, term.id, term.ms);
    try checkBinding(doc, null, 999);
    try testing.expectError(error.InvalidVariable, checkBinding(doc, term.id, term.ms + 1));
    try testing.expectError(error.InvalidVariable, checkBinding(doc, 77, term.ms));
    var duplicate = doc;
    duplicate.variables = &.{ .{ .id = 1, .name = "x", .ms = 1 }, .{ .id = 2, .name = "x", .ms = 2 } };
    try testing.expectError(error.InvalidVariable, validate(duplicate));
}
