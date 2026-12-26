# frozen_string_literal: true

cask "mboxer" do
  version "1.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/thomasporro/mboxer/releases/download/v#{version}/Mboxer.dmg"
  name "Mboxer"
  desc "Read-only viewer for mbox email archives from Gmail, Apple Mail and Thunderbird"
  homepage "https://github.com/thomasporro/mboxer"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :sonoma

  app "Mboxer.app"
  binary "#{appdir}/Mboxer.app/Contents/Helpers/mbox"

  # Mboxer is not signed with a Developer ID or notarized; without this, macOS refuses to open it.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/Mboxer.app"], must_succeed: false
  end

  zap trash: [
    "~/Library/Application Support/Mboxer",
    "~/Library/Caches/local.mboxer",
    "~/Library/HTTPStorages/local.mboxer",
    "~/Library/Preferences/local.mboxer.plist",
    "~/Library/Saved Application State/local.mboxer.savedState",
  ]

  caveats <<~EOS
    Mboxer is not signed with an Apple Developer ID or notarized.
    The cask removes the download quarantine so it opens; if macOS still blocks it, run:
      xattr -dr com.apple.quarantine #{appdir}/Mboxer.app
    The `mbox` command line for agents is linked into your PATH.
  EOS
end
