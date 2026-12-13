cask "quotabuoy" do
  version "1.0.0"
  sha256 "8147098fbd09b999016e2a4ac59b26002594ebef0c48869497864af61f34698e"

  url "https://github.com/cutler-sg/quotabuoy/releases/download/v#{version}/QuotaBuoy-#{version}-macOS.zip"
  name "QuotaBuoy"
  desc "Menu bar quota monitor and desktop widgets for CLIProxyAPI"
  homepage "https://cutler-sg.github.io/quotabuoy/"

  depends_on macos: :sonoma

  app "QuotaBuoy.app"
end
