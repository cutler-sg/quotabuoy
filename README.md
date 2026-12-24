<p align="center"><img src="docs/icon.png" width="88" alt=""></p>
<h1 align="center">QuotaBuoy</h1>
<p align="center"><strong>Know how much AI you have left.</strong><br>
Track Claude Code, Codex, Gemini and Grok usage limits from your Mac menu bar.<br>
Requires a <a href="https://github.com/router-for-me/CLIProxyAPI">CLIProxyAPI</a> server and management key.</p>

<p align="center">
  <a href="https://github.com/cutler-sg/quotabuoy/actions/workflows/build.yml"><img alt="Build status" src="https://github.com/cutler-sg/quotabuoy/actions/workflows/build.yml/badge.svg?branch=stable"></a>
  <a href="#installation"><img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-233858?logo=apple&amp;logoColor=white"></a>
  <img alt="Apple silicon and Intel" src="https://img.shields.io/badge/Mac-Universal-387a86">
  <a href="https://github.com/cutler-sg/quotabuoy/releases/latest"><img alt="Latest version" src="https://img.shields.io/github/v/release/cutler-sg/quotabuoy?color=387a86"></a>
  <a href="#installation"><img alt="Developer ID signed and notarized" src="https://img.shields.io/badge/Developer_ID-Notarized-236b63"></a>
  <a href="https://github.com/cutler-sg/quotabuoy/releases"><img alt="ZIP downloads" src="https://img.shields.io/github/downloads/cutler-sg/quotabuoy/total?filter=*.zip"></a>
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/License-MIT-236b63"></a>
</p>

<p align="center"><a href="https://github.com/cutler-sg/quotabuoy/releases/download/v1.1.0/QuotaBuoy-1.1.0-macOS.zip"><strong>Download for Mac</strong></a> · <a href="https://cutler-sg.github.io/quotabuoy/">Interactive tour</a> · <a href="#supported-providers">Providers</a> · <a href="#privacy">Privacy</a> · <a href="https://github.com/cutler-sg/quotabuoy/issues/new/choose">Report a bug or suggest a feature</a></p>

[![QuotaBuoy on macOS with a two-account desktop widget, four menu bar dials and a Claude weekly forecast](docs/menubar-widgets.png)](https://cutler-sg.github.io/quotabuoy/)

## Will your quota last until reset?

If you've used 64% of a weekly limit with four days left, you can spend about **nine percentage points a day**. QuotaBuoy compares that budget with your recent pace. Open a provider to see the history behind the estimate.

- **Check multiple accounts.** Expand each provider to compare accounts. The first pin controls the ring, the second stays in the overview and clearing both restores the weekly default. Switch between Used and Remaining across the menu bar, charts and widgets.
- **Plan around resets.** See scheduled refills alongside expiring manual credits. Get a reminder 6, 12, 24 or 48 hours before expiry. QuotaBuoy never redeems a credit.
- **Investigate usage drops.** Review up to 90 days of local readings. A drop before the scheduled refill is flagged as a possible early reset.
- **Keep important windows visible.** Choose which dials stay in the menu bar. The dropdown still shows every detected provider.

<details>
<summary><strong>Watch the 11-second walkthrough</strong></summary>

![Switching between used and remaining quota, inspecting Claude's weekly chart and reviewing reset credits](docs/tour.gif)

</details>

<details>
<summary><strong>See the small and medium widgets and dial settings</strong></summary>

![Two desktop widget sizes and the settings for refresh interval and visible providers](docs/settings-widgets.png)

</details>

All screenshots and examples use simulated data.

## Installation

**macOS 14 or later · Apple silicon and Intel.** [Download QuotaBuoy 1.1.0](https://github.com/cutler-sg/quotabuoy/releases/download/v1.1.0/QuotaBuoy-1.1.0-macOS.zip) · [SHA-256 checksum](https://github.com/cutler-sg/quotabuoy/releases/download/v1.1.0/QuotaBuoy-1.1.0-macOS.zip.sha256) · [Release notes](https://github.com/cutler-sg/quotabuoy/releases/latest)

Unzip the signed and notarized app, move it to Applications and open it. Click the menu bar dials to [connect your proxy](#connect-cliproxyapi). To add a desktop widget, right-click the desktop and choose **Edit Widgets → QuotaBuoy**.

### Homebrew

Use the project's own tap.

```sh
brew tap cutler-sg/quotabuoy https://github.com/cutler-sg/quotabuoy.git
brew install --cask cutler-sg/quotabuoy/quotabuoy
```

### Build from source

Build locally with Xcode, Swift 6 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/cutler-sg/quotabuoy.git
cd quotabuoy
xcodegen generate
xcodebuild -project QuotaBuoy.xcodeproj -scheme QuotaBuoy -configuration Debug -derivedDataPath .build/native build
open .build/native/Build/Products/Debug/QuotaBuoy.app --args --demo
```

The demo works offline. Quit it before opening the app again without `--args --demo` for live data.

**Building the widgets from source?** Generate the project with `xcodegen generate --spec widgets.yml` instead. Open `QuotaBuoy.xcodeproj` and select the same Apple development team for both targets. Build and run the app, then right-click your desktop and choose **Edit Widgets → QuotaBuoy**. Edit a widget to pin windows, or leave slots empty for automatic ranking.

## Connect CLIProxyAPI

1. Click the menu bar icon and choose **Connect CLIProxyAPI**.
2. Enter your proxy base URL and management key. Use HTTPS or a loopback address such as `http://127.0.0.1:8317`. Only connect to a proxy you trust.
3. Choose **Test & Save**. QuotaBuoy checks account discovery before saving the key.
4. Choose your dials in **Settings → General**. Use **Pace & Alerts** to configure forecasts and reminders.

The link beside Settings opens the proxy quota dashboard in your default browser without including the management key.

## Optional iPhone and Apple Watch sharing

The free Mac app gathers readings from CLIProxyAPI. In Settings → Accounts, choose nicknames and which providers to expand. For the upcoming companion, enable Settings → iCloud → Share quota readings with iPhone. Use the same Apple Account on both devices. The iPhone displays snapshots from your Mac and does not query providers directly. Keep the Mac app running for fresh readings. Sharing is off by default.

For a build with the publisher included, generate with `xcodegen generate --spec mac.yml`. Custom signing requires your own registered identifiers, App Group and iCloud container. Use the signed release for compatibility with the official companion. This repository contains the Mac app and publisher. The iPhone and Watch apps are distributed separately.

## Supported providers

| Provider | Where the readings come from |
| --- | --- |
| <img src="Logos/provider-claude.png" width="16" alt=""> Claude Code | Claude account limits, model windows and manual resets |
| <img src="Logos/provider-codex.png" width="16" alt=""> OpenAI Codex | Usage windows, additional limits, credits and reset availability |
| <img src="Logos/provider-antigravity.png" width="16" alt=""> Google Antigravity | Gemini and other model groups reported by Antigravity |
| <img src="Logos/provider-grok.png" width="16" alt=""> xAI Grok | Shared quota and available usage breakdowns |
| <img src="Logos/provider-kimi-tile-black.png" width="16" alt=""> Kimi | Limits returned by the Kimi relay |
| <img src="Logos/provider-devin.png" width="16" alt=""> Devin | Usage returned by the Devin relay |

Optional credit monitoring is under Settings → Credits. OpenRouter uses the v8 relay. ElevenLabs uses a separate restricted API key stored in Keychain and sent directly to ElevenLabs. Neither balance is shared with iPhone.

QuotaBuoy tries the v8 management API and falls back to v0. For Claude, Codex and Devin, the Mac prefers recent account observations from CLIProxyAPI. It then tries a quota plugin advertised by the proxy. For missing coverage it can still ask the proxy to relay provider-specific requests, including for Claude and Codex reset credits. A detected account can lack a usable quota endpoint. Such accounts remain visible. Plans and available fields vary.

## Frequently asked questions

**How does the forecast work?** The marker shows time elapsed or remaining. For weekly limits, QuotaBuoy compares the last 48 hours with the most recent 24. It uses the slower rate when both agree on a shortfall. Sparse data, stale readings, resets and significant gaps suppress the estimate. Provider corrections can look like early resets.

**How often does it refresh?** Every 10 minutes by default, and any interval from four minutes to 12 hours. Rate limiting can delay checks. Keep the app running for new measurements. WidgetKit controls when desktop widgets redraw.

**Can I use a provider API key directly?** Live monitoring requires CLIProxyAPI management access. A Claude or OpenAI API key alone won't work.

## Privacy

Your management key stays in macOS Keychain, scoped to the endpoint. The app stores the configured URL in local preferences. Quota requests go through your proxy, which handles upstream credentials. QuotaBuoy includes no analytics service.

Normalized readings stay in `~/Library/Application Support/QuotaBuoy/history.sqlite` for 90 days. Widgets read shared preferences and a local snapshot, have no network entitlement and receive no management key. Cached readings expire after 24 hours.

## Project

[Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · [Report a security issue](SECURITY.md) · [MIT license](LICENSE)

Default builds use QuotaBuoy monograms. The build setting `QUOTABUOY_PROVIDER_LOGOS=YES` includes optional artwork for use where authorized. Provider artwork comes from [CLIProxyAPI Management Center](https://github.com/router-for-me/Cli-Proxy-API-Management-Center/tree/34951f816c2f55b736616b24c2e8e5e14c7af3d4/src/assets/icons). See the [upstream MIT notice](Logos/ManagementCenter-LICENSE.txt). Names and marks belong to their respective owners. QuotaBuoy is independent of the providers.
