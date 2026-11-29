//! Homebrew casks for the zigmkay tap, rendered from a published release's
//! version and `SHA256SUMS`. Pure: no network, files or processes.
const std = @import("std");
const release_version = @import("release_version.zig");

/// The GitHub repository whose `companion-v<version>` releases the cask installs.
const repository = "zigmkay/zigmkay_firmware";

/// The cask token, which is also its file name in the tap's `Casks` directory.
pub const token = "zigmkay";

/// Render the cask for the stable release `version` with the macOS disk image
/// digests listed in `sums`. The tap carries stable releases only, so preview
/// versions are refused.
pub fn render(writer: *std.Io.Writer, version: []const u8, sums: []const u8) !void {
    if (try release_version.channel(version) != .stable) return error.PreviewVersionNotInTap;
    var name_buffer: [128]u8 = undefined;
    const arm = try digest(sums, try std.fmt.bufPrint(&name_buffer, "Zigmkay-{s}-macos-aarch64.dmg", .{version}));
    const intel = try digest(sums, try std.fmt.bufPrint(&name_buffer, "Zigmkay-{s}-macos-x86_64.dmg", .{version}));
    const download = "https://github.com/" ++ repository ++ "/releases/download/companion-v#{{version}}/Zigmkay-#{{version}}";
    try writer.print(
        \\cask "
    ++ token ++
        \\" do
        \\  version "{s}"
        \\
        \\  on_arm do
        \\    sha256 "{s}"
        \\
        \\    url "
    ++ download ++
        \\-macos-aarch64.dmg"
        \\  end
        \\  on_intel do
        \\    sha256 "{s}"
        \\
        \\    url "
    ++ download ++
        \\-macos-x86_64.dmg"
        \\  end
        \\
        \\  name "Zigmkay"
        \\  desc "Keymap editor and companion for ZigMkay keyboards"
        \\  homepage "https://github.com/
    ++ repository ++
        \\"
        \\
        \\  livecheck do
        \\    url :url
        \\    regex(/^companion-v(\d+(?:\.\d+)+)$/i)
        \\    strategy :github_releases
        \\  end
        \\
        \\  depends_on macos: :sequoia
        \\
        \\
    , .{ version, &arm, &intel });
    // The data directory holds the user's keyboard projects, verified rollback
    // firmware and typing progress: zap leaves it, and only removes the then
    // empty parent. See src/platform/app_paths.zig and the bundle identifier
    // in tools/assemble_application.zig.
    try writer.writeAll(
        \\  app "Zigmkay.app"
        \\
        \\  zap trash: [
        \\        "~/Library/Application Support/zigmkay/preferences",
        \\        "~/Library/Caches/zigmkay",
        \\        "~/Library/Preferences/org.zigmkay.companion.plist",
        \\        "~/Library/Saved Application State/org.zigmkay.companion.savedState",
        \\      ],
        \\      rmdir: "~/Library/Application Support/zigmkay"
        \\
        \\  caveats <<~EOS
        \\    Zigmkay is an unsigned build: it has no Apple Developer ID signature and
        \\    is not notarized. Homebrew verified the download against the release
        \\    checksum, but macOS Gatekeeper blocks the first launch. Open Zigmkay
        \\    once, then choose Open Anyway in System Settings > Privacy & Security.
        \\
        \\    `brew uninstall --zap` removes preferences and caches but keeps your
        \\    keyboard projects and typing progress in
        \\      ~/Library/Application Support/zigmkay/data
        \\  EOS
        \\end
        \\
    );
}

/// The lowercase SHA-256 digest that `sums` lists for exactly `name`.
fn digest(sums: []const u8, name: []const u8) ![64]u8 {
    var found: ?[64]u8 = null;
    var lines = std.mem.splitScalar(u8, sums, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0) continue;
        // `sha256sum` output: the digest, a space, then ' ' (text) or '*' (binary).
        if (line.len < 67 or line[64] != ' ' or (line[65] != ' ' and line[65] != '*'))
            return error.InvalidChecksumList;
        var hex: [64]u8 = undefined;
        for (line[0..64], &hex) |c, *out| {
            if (!std.ascii.isHex(c)) return error.InvalidChecksumList;
            out.* = std.ascii.toLower(c);
        }
        if (!std.mem.eql(u8, line[66..], name)) continue;
        if (found != null) return error.DuplicateChecksum;
        found = hex;
    }
    return found orelse error.MissingChecksum;
}

fn renderAlloc(version: []const u8, sums: []const u8) ![]u8 {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    errdefer output.deinit();
    try render(&output.writer, version, sums);
    return output.toOwnedSlice();
}

test "the cask matches its golden file for the published 0.3.1 checksums" {
    const cask = try renderAlloc("0.3.1", @embedFile("homebrew/SHA256SUMS-0.3.1"));
    defer std.testing.allocator.free(cask);
    try std.testing.expectEqualStrings(@embedFile("homebrew/Casks/zigmkay.rb"), cask);
}

test "the cask refuses preview and malformed versions" {
    const t = std.testing;
    const sums = @embedFile("homebrew/SHA256SUMS-0.3.1");
    try t.expectError(error.PreviewVersionNotInTap, renderAlloc("0.4.0-preview.1", sums));
    for ([_][]const u8{ "v0.3.1", "0.3", "0.3.1\"", "0.3.1-rc.1" }) |version|
        try t.expectError(error.InvalidPreviewTag, renderAlloc(version, sums));
}

test "the cask needs exactly one well-formed digest per macOS disk image" {
    const t = std.testing;
    const arm = "7d03f187377e3d4f4a576ea110e4ebe1214f57d5c732c0262c017d2585b6c957  Zigmkay-0.3.1-macos-aarch64.dmg\n";
    const intel = "52DF34CC7116CFBAB4842548A61388E9ED03F739B1AC7E03965CD7753899FAF9 *Zigmkay-0.3.1-macos-x86_64.dmg\r\n";
    // Uppercase digests, binary markers and CRLF line ends are accepted.
    const cask = try renderAlloc("0.3.1", arm ++ intel);
    defer t.allocator.free(cask);
    try t.expectEqualStrings(@embedFile("homebrew/Casks/zigmkay.rb"), cask);
    try t.expectError(error.MissingChecksum, renderAlloc("0.3.1", arm));
    try t.expectError(error.MissingChecksum, renderAlloc("0.3.2", arm ++ intel));
    // Metadata files share the disk image's prefix but are not the disk image.
    try t.expectError(error.MissingChecksum, renderAlloc(
        "0.3.1",
        arm ++ "9c09c110f891df8f10edd1a781dc367d4d7a0c023aed77a6e074c914a79d46f7  Zigmkay-0.3.1-macos-x86_64.dmg.metadata.json\n",
    ));
    try t.expectError(error.DuplicateChecksum, renderAlloc("0.3.1", arm ++ intel ++ arm));
    try t.expectError(error.InvalidChecksumList, renderAlloc("0.3.1", arm ++ intel ++ "not a checksum line\n"));
    try t.expectError(error.InvalidChecksumList, renderAlloc(
        "0.3.1",
        arm ++ "zz" ++ intel[2..],
    ));
    try t.expectError(error.InvalidChecksumList, renderAlloc(
        "0.3.1",
        arm ++ intel[0..64] ++ "\tZigmkay-0.3.1-macos-x86_64.dmg\n",
    ));
}
