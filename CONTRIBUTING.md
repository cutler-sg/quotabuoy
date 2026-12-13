# Feedback and forks

QuotaBuoy is independently maintained. Bug reports and feature suggestions are welcome. Pull requests are limited to repository collaborators.

- For setup help, start with the [installation guide](README.md#installation) and [FAQ](README.md#frequently-asked-questions).
- For bugs and ideas, [search existing issues](https://github.com/cutler-sg/quotabuoy/issues?q=is%3Aissue) first. If you find a match, add a reaction or new reproduction details. Otherwise, [choose an issue form](https://github.com/cutler-sg/quotabuoy/issues/new/choose).
- For vulnerabilities, use [private reporting](SECURITY.md). Keep keys, account identifiers, private URLs, signing assets and raw responses out of public reports. Use synthetic examples.

Issues are reviewed as time permits. There is no guaranteed response time.

## Building your own version

You’re welcome to fork QuotaBuoy and adapt it under the [MIT license](LICENSE). Start from `stable` and follow the [source build instructions](README.md#build-from-source). Edit the XcodeGen specs instead of generated projects. Use your own bundle identifiers and signing team for distribution.

Run `swift test` and the offline demo when changing the app. For quota parsing, use synthetic fixtures covering missing fields, zero usage and reset boundaries. For UI changes, check both appearances.
