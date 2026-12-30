# Homebrew cask for Fox Buddy. The release workflow updates version and sha256 with each release.
#
#   (Homebrew needs this file in a public tap repository; see RELEASING.md.)
cask "fox-buddy" do
  version "1.1.24"
  sha256 "61d44595982691f12eb1e4e3da454823e938e7fd487a50fcdef65900527cb86f"

  url "https://downloads.foxbuddy.app/Fox-Buddy-#{version}.dmg"
  name "Fox Buddy"
  desc "Desktop fox who keeps you company while Claude works"
  homepage "https://foxbuddy.app/"

  livecheck do
    url "https://downloads.foxbuddy.app/appcast.xml"
    strategy :sparkle
  end

  auto_updates true
  depends_on macos: :monterey

  app "Fox Buddy.app"

  uninstall launchctl: ["com.deskbuddy.bridge", "com.deskbuddy.appwatch"],
            quit:      "com.foxbuddy.app"

  zap trash: [
    "~/.desk-buddy",
    "~/Library/LaunchAgents/com.deskbuddy.appwatch.plist",
    "~/Library/LaunchAgents/com.deskbuddy.bridge.plist",
    "~/Library/Preferences/com.foxbuddy.app.plist",
  ]

  caveats <<~EOS
    His chat runs on Claude Code, signed in with a Claude Pro or Max account.
    Open Fox Buddy and choose Set Up when he asks: he installs and signs in to Claude Code for you.
  EOS
end
