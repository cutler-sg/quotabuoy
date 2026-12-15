cask "quotabuoy" do
  version "1.1.0"
  sha256 "599b92ae750350e6b09026821c2f16dc2ea58e04171bce863e1acec2f3f61bdf"

  url "https://github.com/cutler-sg/quotabuoy/releases/download/v#{version}/QuotaBuoy-#{version}-macOS.zip"
  name "QuotaBuoy"
  desc "Menu bar quota monitor and desktop widgets for CLIProxyAPI"
  homepage "https://cutler-sg.github.io/quotabuoy/"

  depends_on macos: :sonoma

  app "QuotaBuoy.app"
end
