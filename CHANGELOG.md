# Changelog

## 1.1.1 · Unreleased

- Read warnings and near-limit percentages more easily in light mode.
- Start with a guided setup screen, and quit from the gear menu in the overview.
- Fix the chart range control occasionally clipping at the edge of the panel.
- Show Claude and xAI extra spending under accounts that have used up their plan. The row is optional and spending stays out of the rings and iCloud.
- Prefer recent account readings already held by CLIProxyAPI, then quota plugins it advertises, before relaying a new request.
- Keep iPhone sharing on when macOS reports an account change for the same Apple Account. If sharing does stop, the overview says why.
- Keep sharing when a provider reports more than 100% used or repeats a limit.
- Report a failed connection once with the time of the last readings, a retry button and a link to its settings.
- Stop marking limits as nearly used up once their refill time has passed.
- Open Settings and quit with the keyboard from every panel view, and open the overview when a widget or alert points to a limit that no longer exists.
- Limit the refresh interval to 12 hours so readings do not expire between checks.
- Identify providers with QuotaBuoy monograms instead of their logos in default builds.

## [1.1.0](https://github.com/cutler-sg/quotabuoy/releases/tag/v1.1.0) · 2026-12-15

- Compare weekly and five-hour limits across accounts. Give each account a nickname and collapse providers individually.
- Pin one limit to the menu bar and a second to the overview. See possible early resets and upcoming refills.
- Check OpenRouter balances through CLIProxyAPI and optionally connect ElevenLabs for credit monitoring.
- Share the latest quota snapshot with the upcoming iPhone and Apple Watch companion through private iCloud. Sharing is off by default. Your proxy management key stays on the Mac.


## [1.0.0](https://github.com/cutler-sg/quotabuoy/releases/tag/v1.0.0) · 2026-12-13

- Monitor CLIProxyAPI accounts in the macOS menu bar and WidgetKit.
- Select Used or Remaining, choose visible dials and pin account windows.
- Review 90 days of history, projected exhaustion and possible early resets.
- Receive optional reminders before manual reset credits expire.
- Store endpoint-specific keys in Keychain and explore the app offline.
