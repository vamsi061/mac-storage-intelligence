# Contributing to Mac Storage Intelligence

Kallepalli Guru Vamsi maintains [Mac Storage Intelligence](https://github.com/vamsi061/mac-storage-intelligence). Contributions are welcome under the [MIT license](LICENSE). Please follow the [code of conduct](CODE_OF_CONDUCT.md).

A small, repeatable example is especially useful. For example, create two hard links to a disposable file and show which total you expect. Keep real home directories, model names, client data and full system logs out of reports. For possible security or data-loss issues, follow [SECURITY.md](SECURITY.md) first.

## Set up a development build

Use a Mac with macOS 13 or later and a Swift 5.9 or newer toolchain. Install Xcode for XCTest. Fork the repository, clone your fork and create a focused branch from `main`.

```sh
swift --version
swift build
swift test -c release
Scripts/build-app.sh
open ".build/Mac Storage Intelligence.app"
```

The app runs with your account's permissions. Use a disposable account for UI tests, with synthetic files and no real model stores. Grant only the access needed to reproduce the issue. Avoid testing removal on personal data, production containers or shared caches.

## Work on a change

- Put filesystem, accounting and recovery rules in `Sources/StorageCore` and views and application state in `Sources/StorageApp`. Follow nearby Swift conventions and keep scans off the main thread.
- Add a regression test in `Tests/StorageCoreTests`. Keep both XCTest and the standalone runner working. Use unique temporary fixtures, clean up only what the test created, and stub external services.
- For changes to deletion, migration or cleanup, document the affected paths, confirmation, cancellation, possible partial failure and recovery. Test refusal when identity, permissions or mount boundaries change.
- For UI changes, include a redacted screenshot, test keyboard navigation and VoiceOver, and check dark and light appearances. Describe how a user knows coverage is incomplete or an estimate is uncertain.

## Verify

| Command | What it exercises |
| --- | --- |
| `swift test -c release` | Swift package tests with XCTest |
| `Scripts/test-scanner.sh` | Standalone core checks, also usable with Command Line Tools |
| `Scripts/test-scanner.sh --mount-boundary` | A temporary APFS disk image, mounted and detached by the fixture |
| `Scripts/test-monitoring-model.sh` | Real model, filesystem events, reconciliation and capacity sampling |
| `Scripts/test-window.sh` | A real app window on a test folder, with screenshots under `.build/screenshots` |
| `swift Scripts/test-site.swift` | Local WebKit layout, image and anchor checks |
| `Scripts/package-dmg.sh` | Universal app, ad-hoc signature and mounted DMG verification |

Run the checks relevant to your change and `git diff --check`. In your pull request, include the macOS version, CPU architecture, Swift version, commands and results. Identify any skipped checks and explain why. Link related issues and keep unrelated formatting changes separate.

CI runs the app and package checks, validates scripts and bundle metadata, and retains the DMG and checksum for seven days. Dependency review checks pull requests. CodeQL analyzes Swift, Python and workflow code separately. Check the logs and security results before merging. The [launch guide](docs/LAUNCH.md) describes the tag and review process.
