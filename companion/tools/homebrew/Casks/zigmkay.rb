cask "zigmkay" do
  version "0.3.1"

  on_arm do
    sha256 "7d03f187377e3d4f4a576ea110e4ebe1214f57d5c732c0262c017d2585b6c957"

    url "https://github.com/zigmkay/zigmkay_firmware/releases/download/companion-v#{version}/Zigmkay-#{version}-macos-aarch64.dmg"
  end
  on_intel do
    sha256 "52df34cc7116cfbab4842548a61388e9ed03f739b1ac7e03965cd7753899faf9"

    url "https://github.com/zigmkay/zigmkay_firmware/releases/download/companion-v#{version}/Zigmkay-#{version}-macos-x86_64.dmg"
  end

  name "Zigmkay"
  desc "Keymap editor and companion for ZigMkay keyboards"
  homepage "https://github.com/zigmkay/zigmkay_firmware"

  livecheck do
    url :url
    regex(/^companion-v(\d+(?:\.\d+)+)$/i)
    strategy :github_releases
  end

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
