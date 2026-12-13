<p align="center"><img src="docs/icon.png" width="96" alt=""></p>

# QuotaBuoy

See how much AI quota you have left and when it resets. QuotaBuoy is a native macOS menu bar app and desktop widget for [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI).

<p align="center">
  <img src="docs/overview.png" width="382" alt="Four provider dials, quota windows and a reset credit expiring soon">
  <img src="docs/history.png" width="382" alt="Weekly usage history with an even pace guide and estimated exhaustion">
</p>

The screenshots use simulated data.

## Get started

1. Download the ZIP from **Releases**, unzip it and move QuotaBuoy to Applications. Requires macOS 14 or later on Apple silicon or Intel.
2. Open QuotaBuoy and click its menu bar icon. Select **Connect CLIProxyAPI**.
3. Enter your proxy base URL and management key, then choose **Test & Save**. Use HTTPS or a loopback address such as `http://127.0.0.1:8317`. Only connect to a proxy you control or trust.
4. Optionally, right-click the desktop, choose **Edit Widgets** and add QuotaBuoy. Edit the widget to pin specific account windows. Empty positions follow the accounts closest to their limits.

To explore without a proxy, quit QuotaBuoy and run `open /Applications/QuotaBuoy.app --args --demo`. Quit and reopen normally to return to live data.

## Using QuotaBuoy

- **Used / Remaining** switches the rings, percentages, charts and widgets together. Each provider dial follows its most used window. Hide dials in Settings without hiding providers in the dropdown.
- **Select a provider** to inspect accounts and limits. The main weekly chart opens first when available. Pick a different limit or browse 1, 7, 30 or 90 days of history.
- **Time markers** show how far through each quota window you are. Estimates require consistent observations and pause after gaps or resets. An early usage drop may also be a provider correction.
- **Calendar** opens the refill and reset credit timeline. Set expiry notifications for 6, 12, 24 or 48 hours beforehand under **Pace & Alerts**. QuotaBuoy never redeems a reset.
- **External link** opens your proxy's quota dashboard in your default browser. The link contains no management key.
- **Refresh** runs every 10 minutes by default. The shortest interval is 4 minutes. Rate limits can delay checks. The widget reads cached data on a schedule controlled by macOS. Keep the app running for new measurements.

## Coverage

QuotaBuoy discovers enabled accounts using the v8 management API, with a v0 fallback. It supports Claude, Codex, Antigravity, xAI, Kimi and Devin through the management relay. Other providers may expose a v8 quota plugin. Some providers offer no usable quota endpoint. These accounts remain visible. Available windows, credits, reset times and model groups depend on the provider.

## Privacy

The app stores your management key in macOS Keychain, scoped to the endpoint. It stores the configured endpoint in local preferences. Quota requests go to your proxy. QuotaBuoy uses the proxy's relay to check upstream services without downloading OAuth credentials. No analytics service is included.

Normalized readings are retained locally for 90 days in `~/Library/Application Support/QuotaBuoy/history.sqlite`. The widget shares a snapshot and display preferences through an App Group. It has no management key or network access. Cached readings expire after 24 hours.

## Build from source

Install Xcode with Swift 6 support and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Run from the repository root.

```sh
swift test
xcodegen generate
xcodebuild -project QuotaBuoy.xcodeproj -scheme QuotaBuoy -configuration Debug -derivedDataPath .build/native build
open .build/native/Build/Products/Debug/QuotaBuoy.app --args --demo
```

For WidgetKit, generate with `xcodegen generate --spec widgets.yml` and select your own signing team for both targets in Xcode. Use unique identifiers for your own distribution. The shared group uses the team's identifier as its prefix.

Provider artwork is rendered from [CLIProxyAPI Management Center](https://github.com/router-for-me/Cli-Proxy-API-Management-Center/tree/34951f816c2f55b736616b24c2e8e5e14c7af3d4/src/assets/icons). See the [upstream MIT notice](Logos/ManagementCenter-LICENSE.txt). Provider names and trademarks belong to their respective owners. QuotaBuoy is an independent project.
