const std = @import("std");
const p = @import("keymap-project");

pub const board = p.Board{
    .id = .{ 'l', 'k', '7', 0, 0, 0, 0, 0 },
    .physical_layout = "export-fixture",
    .key_ids = &.{ "left_0", "right_0" },
    .sides = &.{ .L, .R },
};

pub const document = p.Document{
    .schema_version = 1,
    .board_id = board.id,
    .profile_id = .{ 't', 'e', 's', 't', 0, 0, 0, 0 },
    .physical_layout = board.physical_layout,
    .key_ids = board.key_ids,
    .name = "Export compile fixture",
    .layers = &.{
        .{ .id = 10, .name = "Base", .actions = &.{
            .{ .tap_only = .{ .key_press = .{ .tap_keycode = 4 } } },
            .{ .hold_only = .{ .layer_id = 20 } },
        } },
        .{
            .id = 20,
            .name = "Navigation",
            .actions = &.{ .{ .tap_only = .{ .key_press = .{ .tap_keycode = 80 } } }, null },
        },
        // Never active: its timings and combo exercise exported variables.
        .{ .id = 30, .name = "Timing", .actions = &.{
            .{ .tap_hold = .{
                .tap = .{ .key_press = .{ .tap_keycode = 5 } },
                .hold = .{ .hold_modifiers = .{ .left_shift = true } },
                .tapping_term = .{ .ms = 190 },
                .tapping_term_variable = 1,
            } },
            .{ .tap_with_autofire = .{
                .tap = .{ .key_press = .{ .tap_keycode = 6 } },
                .initial_delay = .{ .ms = 300 },
                .repeat_interval = .{ .ms = 45 },
                .initial_delay_variable = 2,
                .repeat_interval_variable = 3,
            } },
        } },
    },
    .combos = &.{.{
        .key_ids = .{ "left_0", "right_0" },
        .layer_id = 30,
        .timeout = .{ .ms = 35 },
        .timeout_variable = 4,
        .action = .{ .tap_only = .{ .key_press = .{ .tap_keycode = 7 } } },
    }},
    .variables = &.{
        .{ .id = 1, .name = "tapping_term", .ms = 190 },
        .{ .id = 2, .name = "autofire_delay", .ms = 300 },
        // A name the generated file also declares at the top still compiles.
        .{ .id = 3, .name = "keymap", .ms = 45 },
        .{ .id = 4, .name = "combo_timeout", .ms = 35 },
    },
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    const args = try init.minimal.args.toSlice(gpa);
    if (args.len != 2) return error.Usage;
    const bytes = try p.exporter.generate(gpa, .{ .document = document, .sources = &.{} }, board);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = bytes });
}
