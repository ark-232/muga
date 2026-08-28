cask "muga" do
  version "0.1.0"
  sha256 :no_check

  url "https://github.com/ark-232/muga/releases/download/v#{version}/Muga-#{version}.dmg",
      verified: "github.com/ark-232/muga/"
  name "Muga"
  desc "Notch-native usage monitor for Claude Code and Codex"
  homepage "https://github.com/ark-232/muga"

  # Required by brew audit for a cask that is not on a fixed schedule.
  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :tahoe"

  app "Muga.app"

  # The statusline shim is what turns estimated percentages into the provider's own numbers.
  # It lives inside the bundle; the app offers to install it into ~/.claude/settings.json on
  # first launch, and removes it cleanly on uninstall.
  binary "#{appdir}/Muga.app/Contents/MacOS/muga-statusline", target: "muga-statusline"

  zap trash: [
    "~/Library/Application Support/Muga",
    "~/Library/Preferences/dev.arkwerx.muga.plist",
    "~/Library/Caches/dev.arkwerx.muga",
  ]

  caveats <<~EOS
    Muga reads only the local transcripts Claude Code and Codex already write.
    It makes no network requests and is excluded from screen shares.

    For exact figures rather than estimates, open Settings and install the
    statusline hook. It chains to any statusline you already have.
  EOS
end
