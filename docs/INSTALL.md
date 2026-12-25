# Install and verify

The 0.4.0 source targets macOS 13+ on Apple silicon and Intel. See [actual runtime coverage](BENCHMARKS.md) before relying on a specific OS or architecture.

## From a disk image

1. Check the version and signing statement on the [release page](https://github.com/vamsi061/mac-storage-intelligence/releases). An earlier release can have different features. Use only a build whose source you trust.
2. If supplied, save the DMG and matching `SHA256SUMS` in one directory. Run `shasum -a 256 -c SHA256SUMS` there and stop on a mismatch. A checksum from the same source detects transfer errors but cannot establish authorship.
3. Open the disk image, drag **Mac Storage Intelligence.app** to Applications and eject the disk image. Launch the installed app. No account, command-line tools or local model server is needed for storage analysis.
4. Check the automatic scan in Overview, then use **Scan Folder** to limit the primary scope. Start with a disposable folder before trying cleanup. Inspect the selection and its recovery options carefully.

**Current local builds use an ad-hoc signature.** Gatekeeper may reject a download. Keep Gatekeeper, SIP and privacy controls enabled. Build from reviewed source or wait for an authenticated release.

## Build locally

With macOS Command Line Tools and Swift 5.9 or later available, run these commands from the repository root.

```sh
Scripts/package-dmg.sh
cd dist
shasum -a 256 "Mac Storage Intelligence.dmg" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
codesign --verify --all-architectures --strict "Mac Storage Intelligence.app"
lipo -archs "Mac Storage Intelligence.app/Contents/MacOS/MacStorageIntelligence"
open "Mac Storage Intelligence.app"
```

The script builds both slices, verifies the disk image and compares its executable to the staged one. A locally generated checksum is useful for later comparisons. A complete Xcode installation is needed for the XCTest command in [Contributing](../CONTRIBUTING.md).

## Troubleshooting

- **Incomplete scan.** Check Coverage and Settings. Choose the specific folder again in the macOS panel. If necessary, review Files and Folders or Full Disk Access in System Settings → Privacy & Security, then relaunch. Access is optional. System restrictions, exclusions and mounted volume boundaries still apply.
- **Stale folder.** Check monitoring status, that the drive is still mounted, and whether verification is running. Selecting a folder in the browser changes the listing. Use Scan Folder to change monitoring.
- **Unavailable tool.** Start the appropriate local service or check the installed CLI version. A Finder launch may inherit different environment variables from a terminal. Use Add folder for custom model locations.
- **A removal failed.** Read History and inspect the target and Trash before retrying. Stop on any identity, activity or ownership warning. If a partial operation reports a staging path, preserve it and inspect the remaining files. Permanent removal cannot be rolled back by the app.
- **No extra free space.** A copy leaves both files and moving to Trash usually keeps blocks allocated. Snapshots and shared data can affect even permanent deletion. Check the same volume after other writes have settled.

See [Support](../SUPPORT.md) for reporting instructions.

## Maintainer procedure for authenticated distribution

These steps remain pending. Use a clean, reviewed checkout and full Xcode, a Developer ID Application identity with private key in Keychain, and a team-authorized notary account. Confirm a stable bundle identifier before the first signed release. Run only with release authorization. Review Apple's [notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) and [distribution packaging guide](https://developer.apple.com/documentation/security/packaging-mac-software-for-distribution).

Use `security find-identity -v -p codesigning` to choose the identity. Set `IDENTITY` to that full name or certificate hash in your shell. Configure a Keychain profile interactively with `xcrun notarytool store-credentials MSI-Notary`. Never put secrets in the repository or a pull request.

```bash
set -euo pipefail
: "${IDENTITY:?Set IDENTITY to your Developer ID Application identity}"
Scripts/build-app.sh --universal
work=$(mktemp -d "$PWD/.build/signed.XXXXXXXX")
mkdir "$work/image"
app="$work/image/Mac Storage Intelligence.app"
dmg="$work/Mac Storage Intelligence.dmg"
ditto ".build/Mac Storage Intelligence.app" "$app"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$app"
codesign --verify --strict --all-architectures "$app"
ln -s /Applications "$work/image/Applications"
hdiutil create -volname "Mac Storage Intelligence" -srcfolder "$work/image" -format UDZO "$dmg"
codesign --timestamp --sign "$IDENTITY" "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile MSI-Notary --wait --output-format plist > "$work/submission.plist"
test "$(plutil -extract status raw "$work/submission.plist")" = Accepted
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
spctl --assess --type open --context context:primary-signature -v "$dmg"
cd "$work"
shasum -a 256 "Mac Storage Intelligence.dmg" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
```

If submission fails, use `xcrun notarytool log SUBMISSION_ID --keychain-profile MSI-Notary` and resolve all findings. For this single-app image the ticket is stapled to the DMG. Validate the installed app with `spctl --assess --type execute -vv "/Applications/Mac Storage Intelligence.app"` and test a quarantined download on clean Macs before publication. The current tag workflow builds an ad-hoc draft. It must be adapted or its artifacts replaced and verified before a signed release. Recompute checksums after any change to the final filename or bytes.
