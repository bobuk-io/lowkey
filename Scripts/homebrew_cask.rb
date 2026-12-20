cask "lowkey" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/bobuk-io/lowkey/releases/download/v#{version}/lowkey-#{version}-universal.zip"
  name "lowkey"
  desc "Minimal browser that opens saved sites in their own profiles"
  homepage "https://bobuk.io/apps/lowkey/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "lowkey.app"
  binary "#{appdir}/lowkey.app/Contents/Helpers/lowkeyctl"

  zap trash: [
    "~/.config/lowkey",
    "~/Library/Application Support/Lowkey",
    "~/Library/Caches/io.bobuk.lowkey",
    "~/Library/Preferences/io.bobuk.lowkey.plist",
    "~/Library/Saved Application State/io.bobuk.lowkey.savedState",
    "~/Library/WebKit/io.bobuk.lowkey",
  ]
end
