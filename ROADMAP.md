# Open work

## Release gates

- Test on a clean macOS 13 installation, physical Intel hardware and an additional Apple silicon Mac. Investigate Intel linker warnings with full Xcode.
- Verify Developer ID signing, hardened runtime, notarization and the downloaded installation path. Run hosted CI and review CodeQL results.
- Exercise migration on disposable physical storage, including full disks, ejection and disconnects. Verify an actual runtime can switch back to the original.
- Verify removal with disposable live Ollama, Hugging Face and Docker libraries. Record supported tool versions and cases where an external process changes state during confirmation.
- Profile large home scans and duplicate review under memory pressure. Check responsiveness with frequent writes and slow or unreachable mounts.

## Good first contributions

- Add mount classification fixtures for a real WebDAV or FUSE installation. Include only a sanitized filesystem type, source shape and local flag. Keep unknown providers unclassified.
- Test the model filename parser with ambiguous quantization suffixes. Add a regression that avoids an incorrect hint.
- Check the deletion confirmation and coverage sheet with VoiceOver and keyboard-only navigation. Document focus order and fix a missing label.
- Add a regression for an inaccessible destination in broken-link review. Verify that a permission error is never presented as a missing file.
- Check the installation instructions in a clean Command Line Tools environment and document any differences by OS version.

See [Contributing](CONTRIBUTING.md) for fixture isolation and review expectations.
