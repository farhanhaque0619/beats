# Homebrew cask for Overdrive. Install from a clone of this repository with:
#   brew install --cask ./Casks/overdrive.rb
# To publish it in a tap, copy this file into the tap's Casks folder.
cask "overdrive" do
  version :latest
  sha256 :no_check

  url "https://github.com/farhanhaque0619/beats/releases/latest/download/Overdrive.dmg"
  name "Overdrive"
  desc "Sound, display, performance and trackpad controls for the Mac"
  homepage "https://github.com/farhanhaque0619/beats"

  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Overdrive.app"

  zap trash: [
    "~/Library/Preferences/com.farhanhaque.bassline.plist",
    "~/Library/Saved Application State/com.farhanhaque.bassline.savedState",
  ]

  caveats <<~EOS
    Overdrive isn't notarized. If macOS blocks the first launch, open
    System Settings › Privacy & Security and click Open Anyway, or run:
      xattr -dr com.apple.quarantine /Applications/Overdrive.app
  EOS
end
