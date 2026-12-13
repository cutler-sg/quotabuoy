# Contributing to QuotaBuoy

Use [Discussions](https://github.com/cutler-sg/quotabuoy/discussions) for setup questions. Search existing issues before proposing a provider or reporting a bug.

1. Fork the repository and branch from `stable`.
2. Follow the [build instructions](README.md#installation). Edit the XcodeGen specs instead of generated projects.
3. Keep changes focused. For quota parsing, include a small synthetic fixture and test missing fields, zero usage and reset boundaries.
4. Run `swift test` and the offline demo. Check both appearances for UI changes.
5. Submit a pull request targeting `stable`. Describe the behavior, verification and any limits.

Never attach real management responses, private endpoint URLs, account identifiers, keys, local configuration or signing assets. Use [private reporting](SECURITY.md) for vulnerabilities.
