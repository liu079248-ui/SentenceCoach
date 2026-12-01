cask "sentencecoach" do
  version "1.0.0"
  sha256 :no_check # Replace with SHA-256 from SentenceCoach.dmg.sha256 on release

  url "https://github.com/liu079248-ui/SentenceCoach/releases/download/v#{version}/SentenceCoach.dmg",
      verified: "github.com/liu079248-ui/SentenceCoach/"
  name "SentenceCoach"
  name "写句子"
  desc "Local-first macOS English writing coach for native Chinese speakers"
  homepage "https://github.com/liu079248-ui/SentenceCoach"

  depends_on macos: ">= :sonoma"

  app "SentenceCoach.app"

  postflight do
    # Remove quarantine attribute for ad-hoc signed community releases so first launch works smoothly.
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/SentenceCoach.app"],
                   sudo: false
  end

  zap trash: [
    "~/Library/Application Support/SentenceCoach",
    "~/Library/Preferences/com.sentencecoach.app.plist",
  ]
end
