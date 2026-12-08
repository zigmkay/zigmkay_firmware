//! The native editor and companion (`-Ddesktop`): the application
//! executable, `test-desktop` SDL dummy/software fixtures and the explicit
//! `test-native` tray fixture.
const std = @import("std");
const Modules = @import("Modules.zig");
const tests = @import("tests.zig");
const Compile = std.Build.Step.Compile;

/// Consolidated desktop test roots wired when `-Ddesktop` is enabled.
pub const test_roots = [_][]const u8{
    "src/desktop/test_gui_all.zig",
    "src/desktop/icon_resources.zig",
    "src/desktop/key_editor_ui.zig",
    "src/platform/test_gui_all.zig",
    "tests/test_desktop_all.zig",
};

/// Individual desktop test files deferred by `tests-reached` when `-Ddesktop`
/// is disabled.
pub const deferred_test_files = [_][]const u8{
    "tests/desktop_vectors.zig",
    "src/platform/window_placement.zig",
    "src/platform/single_instance.zig",
    "src/desktop/application_icons.zig",
    "src/platform/events.zig",
    "tests/editor_frame.zig",
    "src/desktop/icon_resources.zig",
    "src/desktop/components/key.zig",
    "src/desktop/onboarding_ui.zig",
    "src/desktop/keyboard_ui.zig",
    "src/desktop/key_editor_ui.zig",
    "src/desktop/practice_keyboard_ui.zig",
    "src/desktop/practice_sheets_ui.zig",
    "src/desktop/practice_key_change_ui.zig",
    "src/desktop/practice_tap_hold_ui.zig",
    "src/platform/companion_window.zig",
};

/// SDL dummy/software fixtures of the application: flag and frame count.
const fixtures = [_]struct { []const u8, []const u8 }{
    .{ "--offline-frames", "3" },
    .{ "--offline-host-layout-frames", "3" },
    .{ "--offline-linux-setup-frames", "8" },
    .{ "--offline-onboarding-frames", "24" },
    .{ "--offline-catalog-frames", "56" },
    .{ "--offline-status-frames", "68" },
    .{ "--offline-variables-frames", "28" },
    .{ "--offline-drawers-frames", "36" },
    .{ "--offline-practice-frames", "3" },
    .{ "--offline-tutor-frames", "124" },
    .{ "--offline-companion-frames", "9" },
    .{ "--offline-source-refresh-frames", "3" },
};

/// Native fixture runs the documentation screenshots come from, in order.
/// They open windows, so they run one after the other.
const doc_fixtures = [_][]const []const u8{
    &.{ "--native-tutor-frames", "124" },
    &.{ "--native-status-frames", "68" },
    &.{ "--native-drawers-frames", "36" },
    &.{ "--native-onboarding-frames", "24" },
};

/// Fixture frames (`src/app/fixtures.zig`) the documentation shows, with the
/// size each is shrunk to, relative to the companion directory. The Tutor
/// shows its dark gallery scenes.
const doc_screenshots = [_]struct { []const u8, []const u8, []const u8 }{
    .{ "typing-practice-gallery/0-dark.bmp", "docs/screenshots/typing-practice/active-practice.png", tutor_size },
    .{ "typing-practice-gallery/0-dark.bmp", "../assets/screenshots/tutor.png", tutor_size },
    .{ "typing-practice-gallery/1-dark.bmp", "docs/screenshots/typing-practice/shift-guidance.png", tutor_size },
    .{ "typing-practice-gallery/2-dark.bmp", "docs/screenshots/typing-practice/layers-combos.png", tutor_size },
    .{ "typing-practice-gallery/3-dark.bmp", "docs/screenshots/typing-practice/next-lesson.png", tutor_size },
    .{ "typing-practice-gallery/4-dark.bmp", "docs/screenshots/typing-practice/stages.png", tutor_size },
    .{ "typing-practice-gallery/5-dark.bmp", "docs/screenshots/typing-practice/progress.png", tutor_size },
    .{ "typing-practice-gallery/6-dark.bmp", "docs/screenshots/typing-practice/test-keys.png", tutor_size },
    .{ "typing-practice-gallery/22-dark.bmp", "docs/screenshots/typing-practice/test-layout-released.png", tutor_size },
    .{ "typing-practice-gallery/15-dark.bmp", "docs/screenshots/typing-practice/tap-hold-test-layout.png", tutor_size },
    .{ "typing-practice-gallery/16-dark.bmp", "docs/screenshots/typing-practice/tap-hold-tutor.png", tutor_size },
    .{ "typing-practice-gallery/17-dark.bmp", "docs/screenshots/typing-practice/tap-hold-progress.png", tutor_size },
    .{ "typing-practice-gallery/24-dark.bmp", "docs/screenshots/typing-practice/new-profile.png", tutor_size },
    .{ "typing-practice-gallery/25-dark.bmp", "docs/screenshots/typing-practice/profiles.png", tutor_size },
    .{ "typing-practice-gallery/26-dark.bmp", "docs/screenshots/typing-practice/refresh-lesson.png", tutor_size },
    .{ "typing-practice-gallery/7-dark.bmp", "docs/screenshots/typing-practice/settings.png", tutor_size },
    .{ "editor-status/6.bmp", "../assets/screenshots/editor.png", "1600x1111" },
    .{ "editor-drawers/0.bmp", "../assets/screenshots/combos.png", "1200x833" },
    // The onboarding gallery's dark My Keyboards frame.
    .{ "keyboard-onboarding-gallery/wizard-5.bmp", "../assets/screenshots/my-keyboards.png", "1200x800" },
};

const tutor_size = "1440x940";

/// Returns the application executable.
pub fn add(s: *tests.Suite, test_fixtures: tests.Fixtures) *Compile {
    const b = s.b;
    const mods = s.mods;
    const g = mods.gui.?;
    const step = s.steps.test_desktop;

    const desktop_gui_tests = mods.root("src/desktop/test_gui_all.zig", g.desktop_gui_test_deps);
    for ([_][]const u8{ "tray.png", "tray-template.png", "tray.ico", "window.png", "window@2x.png" }) |name|
        desktop_gui_tests.addAnonymousImport(name, .{ .root_source_file = g.icon_files.path(b, name) });
    _ = s.add(step, .desktop, desktop_gui_tests);
    _ = s.add(step, .desktop, g.icon_resources);
    _ = s.add(step, .desktop, g.key_editor_ui);
    _ = s.unit(step, .desktop, "src/platform/test_gui_all.zig", g.platform_gui_test_deps);
    tests.headless(s.unit(step, .desktop, "tests/test_desktop_all.zig", g.tests_desktop_deps));
    if (test_fixtures.app_tests) |run| step.dependOn(&run.step);

    const app = b.addExecutable(.{ .name = "zigmkay-companion", .root_module = mods.root("src/app/main.zig", g.app_deps) });
    if (s.cfg.target.result.os.tag == .windows) {
        app.root_module.addWin32ResourceFile(.{ .file = g.icon_files.path(b, "application.rc") });
        // A double-clicked release opens no console window next to the
        // editor. Development builds keep the console for their log output.
        if (s.cfg.release) app.subsystem = .windows;
    }
    s.steps.check.dependOn(&app.step);
    for (fixtures) |fixture| step.dependOn(&tests.addGuiFixture(b, app, &.{ fixture[0], fixture[1] }).step);

    // Renders the fixtures natively and rewrites the PNGs the docs show.
    var previous: ?*std.Build.Step = null;
    for (doc_fixtures) |args| {
        const fixture = b.addRunArtifact(app);
        fixture.addArgs(args);
        fixture.setCwd(b.path("."));
        if (previous) |step_before| fixture.step.dependOn(step_before);
        previous = &fixture.step;
    }
    const converter = b.addExecutable(.{ .name = "doc-screenshots", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/doc_screenshots.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseFast,
    }) });
    s.steps.check.dependOn(&converter.step);
    const convert = b.addRunArtifact(converter);
    convert.setCwd(b.path("."));
    for (doc_screenshots) |shot| convert.addArg(b.fmt(".zig-cache/{s}={s}@{s}", shot));
    convert.step.dependOn(previous.?);
    s.steps.doc_screenshots.dependOn(&convert.step);

    // Installs and removes a real tray icon with a hidden window.
    const tray = b.addRunArtifact(app);
    tray.addArgs(&.{ "--native-tray-frames", "3" });
    s.steps.test_native.dependOn(&tray.step);
    return app;
}
