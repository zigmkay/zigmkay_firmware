cask "zigmkay@preview" do
  version "0.4.0-preview.1"

  on_arm do
    sha256 "6f06f701ab2a996b4112974d5cdf6d0f6220da44d0ebf447a92bbafd54987ec1"

    url "https://github.com/zigmkay/zigmkay_firmware/releases/download/companion-v#{version}/Zigmkay-#{version}-macos-aarch64.dmg"
  end
  on_intel do
    sha256 "0ff7fb5a6b120cfc8a537a21be2a1088e547ffbc79d81ccd03e838be60ec735b"

    url "https://github.com/zigmkay/zigmkay_firmware/releases/download/companion-v#{version}/Zigmkay-#{version}-macos-x86_64.dmg"
  end

  name "Zigmkay Preview"
  desc "Keymap editor and companion for ZigMkay keyboards"
  homepage "https://github.com/zigmkay/zigmkay_firmware"

  livecheck do
    url "https://github.com/zigmkay/zigmkay_firmware.git"
    regex(/^companion-v(\d+(?:\.\d+)+-preview\.\d+)$/i)
    strategy :git
  end

  conflicts_with cask: "zigmkay"
  depends_on macos: :sequoia

  app "Zigmkay.app"

  zap trash: [
        "~/Library/Application Support/zigmkay/preferences",
        "~/Library/Caches/zigmkay",
        "~/Library/Preferences/org.zigmkay.companion.plist",
        "~/Library/Saved Application State/org.zigmkay.companion.savedState",
      ],
      rmdir: "~/Library/Application Support/zigmkay"

  caveats <<~EOS
    Zigmkay is an unsigned build: it has no Apple Developer ID signature and
    is not notarized. Homebrew verified the download against the release
    checksum, but macOS Gatekeeper blocks the first launch. Open Zigmkay
    once, then choose Open Anyway in System Settings > Privacy & Security.

    `brew uninstall --zap` removes preferences and caches but keeps your
    keyboard projects and typing progress in
      ~/Library/Application Support/zigmkay/data
  EOS
end
