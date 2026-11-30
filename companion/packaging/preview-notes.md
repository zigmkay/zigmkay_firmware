These downloads are **unsigned previews**. Zig, its libraries, firmware sources,
the pinned dependency closure, native runner sources and flash tools are bundled.
Users do not need to install Zig or an SDK. Normal startup monitors keyboards;
flashing requires the application's explicit Flash action.

Downloads: Apple Silicon and Intel macOS 15 DMGs, Windows 11 x86_64 portable EXE,
and Linux x86_64 AppImage (glibc 2.35 or later; Ubuntu 22.04 baseline).

On macOS, Homebrew installs the DMG for your Mac and checks it against
`SHA256SUMS`:

```sh
brew install --cask zigmkay/tap/zigmkay
brew upgrade --cask zigmkay
```

Preview releases have their own cask, `zigmkay/tap/zigmkay@preview`; it replaces
the stable cask rather than installing beside it. A new release reaches the tap
once its cask pull request on
[zigmkay/homebrew-tap](https://github.com/zigmkay/homebrew-tap) is merged.

macOS may block an unsigned application; use the explicit **Open Anyway** control
in Privacy & Security only after verifying the download and its checksum.
Windows SmartScreen may show an unknown-publisher warning. This preview has no
Developer ID, notarization or Authenticode signature.

On Linux, make the AppImage executable with `chmod +x Zigmkay-*.AppImage`.
If FUSE mounting is unavailable, run `./Zigmkay-*.AppImage --appimage-extract`,
then `./squashfs-root/AppRun`. The static runtime does not require libfuse2.
Flashing needs no extra setup. For the live keyboard connection, the editor
offers to install its udev rule (`usr/share/zigmkay/70-zigmkay.rules`) through
the system password dialog when it finds a keyboard it may not open; see the
repository's preview documentation for the manual way. GNOME shows the tray
icon only with the AppIndicator extension; the editor explains this once.

Windows and Linux flashing copy the validated UF2 onto the RP2040 BOOTSEL USB
mass-storage volume and then wait for a coherent firmware identity. Transfer completion alone does not establish success and
cannot provide picotool's flash read-back. Disconnect additional BOOTSEL devices.

The typing tutor saves its progress locally, per person and layout, in the
`tutor` folder of the application data directory; there is no account or cloud
sync. It neither reads nor changes a `typing-practice` history directory left
by an earlier preview.

`SHA256SUMS`, `release-metadata.json` and per-download metadata record provenance
and hashes. `corresponding-source.tar.gz` contains this application and selected
dependency sources, including platform-specific dependency archives.

Native device and real Windows driver-free flashing acceptance require a separate
hardware task. Automated release verification does not access keyboards or flash
devices. Signing, installers, Flatpak and automatic updates are follow-up work.
