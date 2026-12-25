# Security policy

Report unexpected deletion, writes outside a chosen folder, unsafe command execution, exposure of personal data or suspected tampering with a build privately. Do not post details in public issues, discussions or pull requests.

## Private reports

Use [GitHub's private vulnerability report form](https://github.com/vamsi061/mac-storage-intelligence/security/advisories/new). If GitHub does not offer private reporting, open a [public contact request](https://github.com/vamsi061/mac-storage-intelligence/issues/new?title=Request%20a%20private%20security%20contact) asking [Kallepalli Guru Vamsi](https://github.com/vamsi061) to enable it. Include **only** the contact request. Wait for a private channel before sharing details.

Include the app version or commit, download source, macOS version, chip family, permissions, expected behavior and observed impact. Share minimal steps using synthetic files in a disposable folder. Redact usernames, paths, prompts, model names, credentials and unrelated file listings. Never risk real data to reproduce an issue.

## Scope and response

The current development branch and latest release are the primary targets for fixes. Reports against older builds are welcome. Backports are evaluated individually. Avoid repeating a destructive action on an affected machine.

Maintainers should acknowledge the report privately, confirm impact with an isolated fixture, agree on disclosure timing with the reporter, and prepare a fix and regression test. If a build is affected, identify the impacted versions and safe mitigation in the advisory and release notes. Credit reporters only with their permission.

## Verifying builds

Use the [project's releases](https://github.com/vamsi061/mac-storage-intelligence/releases) and check the signing status stated for the exact build. SHA-256 verifies the download against the supplied checksum. Anyone who could replace both files could also change that checksum. An ad-hoc signature provides no verified developer identity. Keep Gatekeeper and System Integrity Protection enabled.
