# Executable preview releases

Preview packaging targets macOS 15 on Apple Silicon and Intel, Windows 11 on
x86_64, and glibc Linux on x86_64 (Ubuntu 22.04 / glibc 2.35 baseline). Users do
not need Zig. Every download contains Zig 0.17.0, its library tree, immutable
firmware packages, native runner sources and flash tools. Missing resources fail
locally; firmware builds use the bundled compiler with `--system` and do not
download replacements. Linux uses AppImage rather than a sandboxed Flatpak;
Flatpak device and USB-portal integration remains future work.

These are unsigned previews. Read the [download notes](../packaging/preview-notes.md)
for OS launch restrictions. No release has been published merely by adding this
workflow. Current evidence is local Apple Silicon packaging, offline firmware
and runner checks; the other native release lanes must pass in CI before release.

## Building and packaging

Use exactly Zig 0.17.0. On the native host:

```sh
zig build bundle tools -Dbundle \
  -Drelease -Doptimize=safe -Drevision="$(git rev-parse HEAD)" -j2
```

On macOS also pass `-Dmacos-sdk="$(xcrun --show-sdk-path)"`. The release graph
uses baseline CPUs and explicit minimum OS versions, including the native flash
helpers. The installed layouts are `zig-out/Zigmkay.app`, `zig-out/Zigmkay.exe`
and `zig-out/Zigmkay.AppDir`. Linux's Zig `AppRun` resolves the application and
libraries from its own location; the application resolves resources from its
executable. User projects, exports and compiler caches stay in
the existing platform user-storage locations, outside the installation/mount.

Run `zig-out/bin/release package ABSOLUTE_PACKAGE_PATH ABSOLUTE_OUTPUT_DIRECTORY
SOURCE_COMMIT` to create the DMG, portable EXE or AppImage. Windows uses
`release.exe`. Packaging is a developer/CI operation and may acquire pinned
packaging tools and corresponding sources. The installed application never does.
AppImage inputs use [tagged release asset IDs and SHA-256 pins](../packaging/appimage-pins.zon)
(continuous releases delete their assets when they rebuild);
the runtime is supplied with `--runtime-file`, avoiding appimagetool's default
latest-runtime download. Tool pins must be reviewed together with their sources.

Linux packaging requires Ubuntu 22.04 build libraries, `readelf`, `ldd`, `curl`,
`tar`, `xkb-data`, `libx11-data`, and enabled `deb-src` package indexes. It
inspects every shipped ELF executable/shared library, including Zig and helpers;
bundles non-baseline dependencies and SDL native backends, XKB layout and Compose
data and library notices; and rejects GLIBC requirements above 2.35. glibc, its loader and graphics-driver libraries
remain system-provided. Exact installed source package versions are downloaded
into the corresponding-source directory. macOS rejects non-system dynamic
dependencies. Windows inspects ordinary and delay-loaded PE imports for every
shipped executable and DLL against the Windows system-library allowlist.

The DMG contains the application and an Applications shortcut. Application
metadata records version, source revision, architecture and minimum OS. Build
resources have a bundle identity and tool hashes; per-asset JSON adds supported
database, record, timing, metric and generator versions. Package hashes are
computed after packaging. Future signing must reseal hashes of nested executables;
the Windows payload reader currently expects its footer at EOF, so appending an
Authenticode signature requires a reader change before signing.

## Linux launch and device permissions

Use `chmod +x Zigmkay-*.AppImage`, then launch the file. The modern static runtime
does not need a separate libfuse2 package. If the kernel cannot mount FUSE:

```sh
./Zigmkay-*.AppImage --appimage-extract
./squashfs-root/AppRun
```

Both forms use the same persistent user-data directories. Keep the extracted
directory intact. Flashing needs no system rule: the editor copies the UF2 onto
the RPI-RP2 volume that udisks2 mounts for the desktop user. Neither form installs
system rules silently. When a keyboard is found but its hidraw node cannot be
opened, the editor prompts the user with **Allow access**, **Not now**,
**Don't ask again**, and a **Learn more** link to
[linux-permissions.md](linux-permissions.md). Clicking **Allow access** runs
`pkexec tee /etc/udev/rules.d/70-zigmkay.rules` with the bundled
[udev rule](../packaging/linux/70-zigmkay.rules) on stdin: polkit asks for the
administrator password, the editor never sees it, and nothing keeps running as
root. The rule lets a local logged-in user access the companion HID interface
(FAFA:00F0). Without polkit, install it by hand:

```sh
sudo install -m 0644 squashfs-root/usr/share/zigmkay/70-zigmkay.rules /etc/udev/rules.d/70-zigmkay.rules
sudo udevadm control --reload-rules
```

Reconnect the keyboard after either installation. The `uaccess` rules grant an active local
session access; remote/headless users need an administrator's explicit device
access policy. macOS retains picotool. Windows and Linux copy onto the BOOTSEL
mass-storage volume with the bundled Zig transfer helper, with no WinUSB setup or
udev rule. It rejects multiple matching devices, verifies USB ancestry plus
`INFO_UF2.TXT`, revalidates the volume identity (Windows: GUID/serial/disk/USB;
Linux: block device, USB device, serial and mount point), checks frozen UF2 bytes
and hash, and writes directly to the verified volume. On Linux an unmounted volume
is mounted once with `udisksctl mount`. Cancellation stops and joins
the helper; discovery and transfer are bounded, with no automatic retry. Copying
completes the transfer; only the existing coherent live firmware handshake
completes flashing. There is no mass-storage byte-for-byte flash read-back.
Version-1 tool and bundle descriptors continue to use picotool; version 2 records
the backend and the executable hashes (the wrapper hash identifies the helper).

## CI and publishing

The [application workflow](../../.github/workflows/companion-application-bundle.yml) preserves
the focused Windows diagnostic/GUI modes and builds four native release targets
on `main`, uploading downloadable packages without publishing. Linux runtime jobs
exercise mounted and extracted AppImages on Ubuntu 22.04 and 24.04.
Pull requests run a faster subset: macOS arm64, Windows and Linux packages, the
macOS representative offline check and the Linux runtime on Ubuntu 24.04. The
`full-ci` label runs the complete `main` set on a PR. A new push cancels the PR's
running checks. Offline checks relocate packages into paths with spaces/Unicode,
deny networking and system Zig/SDK access, use read-only resources and empty
compiler caches, and build firmware/native runners for catalog selectors cold and
warm. Windows uses filesystem ACLs and firewall policy in addition to PATH
isolation.

To tag and publish a companion release from GitHub, run the
[Release Companion](../../.github/workflows/companion-release.yml) workflow on
`main` (optionally supplying a version to update `companion/build.zig.zon`). It
creates and pushes the annotated `companion-v<version>` tag and invokes the
application bundle workflow to build, verify and publish all four platform
artifacts, `SHA256SUMS`, metadata and `corresponding-source.tar.gz` as a GitHub
Release. Manually pushed `companion-vMAJOR.MINOR.PATCH` (stable release) and
`companion-vMAJOR.MINOR.PATCH-preview.N` (prerelease) tags also trigger
publishing. The version after the `companion-` prefix must exactly match
`companion/build.zig.zon` and point to a commit belonging to `main`. Source,
storage, native desktop and packaged-runtime jobs run against that commit. Only
the tagging step and final publish job request `contents: write`; publishing
waits for all required jobs, validates four downloads and their metadata/hashes,
prepares corresponding sources and `SHA256SUMS`, then creates a draft, uploads
assets and publishes the release. All Actions are pinned by commit. Failed gates
never run publishing. A failed draft upload can be resumed; a rerun against an
already published release refuses to replace its assets.

Run `zig build test-practice test-jobs` for focused offline contracts, and `zig build check test` for the
full source suite. Packaging outputs belong in caches. Native Windows driver-free flashing and
desktop/device acceptance need a separately requested hardware task.

## Homebrew tap

macOS users install stable releases with `brew install --cask zigmkay/tap/zigmkay`
and update them with `brew upgrade --cask zigmkay`. The cask lives in
`Casks/zigmkay.rb` of the `zigmkay/homebrew-tap` repository: the official
`homebrew/cask` tap does not take applications without a Developer ID signature
and notarization.

`zig build tools` builds the generator. From `companion/`, run:

```sh
zig-out/bin/release homebrew-cask [--preview] VERSION SHA256SUMS TAP_DIRECTORY
```

It writes the cask into `TAP_DIRECTORY/Casks` and prints its path there. The cask
has the URL and digest of each macOS DMG from the release's `SHA256SUMS` in
`on_arm`/`on_intel`, `app "Zigmkay.app"`, a livecheck on `companion-v*`
releases, a `zap` for the preferences and cache directories and caveats about
the unsigned build and Gatekeeper. `zap` keeps the data directory with the
user's projects, rollback firmware and typing progress. The stable cask
`zigmkay` refuses preview versions. `--preview` renders `zigmkay@preview`, which
accepts only preview versions and conflicts with `zigmkay`.

`test-jobs` compares the rendered casks with the golden files in
[`tools/homebrew`](../tools/homebrew), and the macOS practice contracts job runs
`brew style` on them. After changing the cask, render the golden files again and
review the difference:

```sh
zig build tools -Donly=practice
zig-out/bin/release homebrew-cask 0.3.1 tools/homebrew/SHA256SUMS-0.3.1 tools/homebrew
zig-out/bin/release homebrew-cask --preview 0.4.0-preview.1 \
  tools/homebrew/SHA256SUMS-0.4.0-preview.1 tools/homebrew
```

After the Release Companion workflow publishes a release, it runs the
[Companion Homebrew cask](../../.github/workflows/companion-homebrew.yml)
workflow, which renders the cask into a checkout of the tap on macOS. It validates the cask with
`brew style`, `brew audit --cask --online --strict`, an Intel `brew fetch`, and
an install and `--zap` uninstall of the published DMG. Then it pushes the
branch `zigmkay-<version>` to the tap and opens a pull request, or updates the
open one. A cask the tap already carries is left alone. The job needs the
repository secret `HOMEBREW_TAP_TOKEN`: a fine-grained token for the tap
repository alone, with read and write access to its contents and pull requests.
Without the secret the job only leaves a notice. The repository variable
`HOMEBREW_TAP_REPOSITORY` names another tap repository. Preview releases do the
same for `Casks/zigmkay@preview.rb` on the branch `zigmkay@preview-<version>`.
To retry, or for a release published from a tag
pushed by hand, run Companion Homebrew cask from the Actions tab with the
release tag, for example `companion-v0.3.2`. Only the latest release of each
channel passes: `brew audit --strict` fails a cask older than the version
livecheck finds.

To set up the tap once:

1. Create the public repository `zigmkay/homebrew-tap` with a default branch,
   for example with a README.
2. Add the `HOMEBREW_TAP_TOKEN` secret to this repository.
3. Run Companion Homebrew cask with the current release tag and merge the pull
   request it opens on the tap, which adds `Casks/zigmkay.rb`. Without the
   workflow, render the cask into a clone of the tap and commit it:

   ```sh
   gh release download companion-vX.Y.Z --repo zigmkay/zigmkay_firmware \
     --pattern SHA256SUMS --dir "$TMPDIR/zigmkay-release"
   zig-out/bin/release homebrew-cask X.Y.Z "$TMPDIR/zigmkay-release/SHA256SUMS" /path/to/homebrew-tap
   ```

The first preview release opens the pull request that adds
`Casks/zigmkay@preview.rb`. Users install previews with
`brew install --cask zigmkay/tap/zigmkay@preview`; the two casks install the
same application and conflict with each other.

References: [AppImage concepts](https://docs.appimage.org/introduction/concepts.html),
[appimagetool](https://github.com/AppImage/appimagetool#usage),
[static runtime](https://github.com/AppImage/type2-runtime),
[picotool driver requirements](https://github.com/raspberrypi/picotool#zadig),
[RP2040 UF2 workflow](https://www.raspberrypi.com/documentation/microcontrollers/pico-series.html#drag-and-drop-a-program-onto-your-pico-series-device),
[Flatpak device permissions](https://docs.flatpak.org/en/latest/sandbox-permissions.html).
