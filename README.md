<img src="docs/assets/icon.png" width="88" alt="">

# Mac Storage Intelligence

Find out which folders, build caches and local AI models are using your Mac’s storage. Inspect the evidence before removing anything. This native SwiftUI app runs locally with no account, API key or subscription.

**0.4.0 developer preview** · [Installation](docs/INSTALL.md) · [Benchmarks](docs/BENCHMARKS.md) · [Security](SECURITY.md) · [Contribute](CONTRIBUTING.md)

![Storage overview with measured free, occupied and shared storage and scan coverage](docs/assets/overview.png)

These are captures of the running SwiftUI window with a disposable folder. The volume figures come from the test Mac.

## Try it

The Universal build targets macOS 13 or later on Apple silicon and Intel. Runtime verification so far covers an M4 Mac. The local build is ad-hoc signed and has no notarization. Gatekeeper may block a downloaded copy. The [GitHub releases](https://github.com/vamsi061/mac-storage-intelligence/releases) may be older than this source.

To try the current code with a Swift 5.9+ macOS toolchain, run the following from a checkout.

```sh
Scripts/build-app.sh
open ".build/Mac Storage Intelligence.app"
```

To make the Universal installer, run `Scripts/package-dmg.sh`. Open `dist/Mac Storage Intelligence.dmg`, drag the app to Applications and eject the image. No developer tools are needed to run the bundled app. See the [installation guide](docs/INSTALL.md) for verification and troubleshooting.

## Find the space

- **Overview** samples the selected volume about once a second and plots available space over time. The initial scan uses your home or the last validated folder. Check coverage for failed reads. Additional local volumes are opt-in under Settings.
- **Storage explorer** supports breadcrumbs, folder sizes, a monitored tree and treemap, search, sorting, filters, hidden files, Quick Look and Finder reveal. **Large files** ranks retained entries. **Applications** shows bundles and related locations.
- **Duplicates** checks a local folder you select. It compares full SHA-256 hashes for same-size, nonempty files, counts hard links once and reports broken symbolic links separately. Review paths before acting. Identical bytes can belong to different applications.
- **Developer storage** checks for supported npm, pnpm, yarn, uv and Homebrew caches and local Docker resources. **Cleanup** includes pip and rules for build artifacts, logs, Xcode, Gradle and other stores. Detection alone never authorizes a cleanup command. Some locations are inspection-only.

![Storage explorer showing a disposable folder, measured directory sizes, breadcrumbs and filters](docs/assets/explorer.png)

## Review local AI storage

| Source | Evidence and actions |
| --- | --- |
| Ollama | Local service inventory and loaded state, metadata, available layer-sharing evidence and exact-name removal via Ollama. Unknown activity blocks removal. |
| Hugging Face Hub | Repositories, cached revisions, logical and allocated sizes and repeated blob references. Removal requires a compatible local `hf` CLI and passing safety checks. |
| LM Studio, llama.cpp, MLX and standalone weights | Folder and filename discovery including GGUF and Safetensors. Use **AI models → Add folder** for another library, including an external drive. The choice lasts for that view. |

Compare a planned download size to available capacity on each volume. Filename quantization hints and old access dates are clues. The older-files filter requires both access and modification to be at least 90 days old. Timestamps may be incomplete or changed by a scan. Discovery stops at 10,000 local weights.

For a standalone file, use **Duplicates → Choose folder → Model migration → Copy to drive**. Close the model first. Choose a different writable local external drive. The app stages, flushes and re-reads the copy, checks its SHA-256 and refuses to overwrite an existing destination. Select the new copy in your runtime yourself. The original remains available for rollback. **Copying alone frees no space.** Managed stores, linked files and recognized split weights are excluded.

## Cleanup and privacy

1. Select items in the explorer and choose **Delete** or **Delete Selected**. Check paths, sizes, restrictions and consequences in the preview. Nothing is deleted by a scan.
2. Prefer **Move to Trash**. Restore items from Finder before emptying it. A failed Trash move never switches to permanent deletion. Installed apps are Trash-only and may leave support files. Permanent removal has no in-app undo.
3. Review **History** for outcomes and measured changes where available. Partial operations can leave some items removed. An available-space change includes other activity on that volume.

File deletion checks ownership, process references, mount boundaries, identity and directory contents. It rejects protected paths, ambiguous links and recognized managed resources. Process visibility and file-type identification have limits. Keep backups. See [security reporting](SECURITY.md).

Ordinary scans read metadata. Duplicate review and migration read file contents. Optional integrations inspect local metadata, contact local services or run installed tools. No app telemetry is required. Preferences and history can contain private paths. Redact them before sharing reports.

APFS snapshots, clones, shared blocks, purgeable space and Trash affect recovery. Allocated bytes can overlap across clones. Measured roots, volume usage and estimated recovery answer different questions. Permission failures, exclusions and unscanned volumes leave gaps. Network and virtual mount labels describe observed filesystems, never a provider or a speed guarantee.

## Development

```sh
swift test -c release                    # Full Xcode with XCTest
Scripts/test-scanner.sh                  # Standalone Command Line Tools runner
Scripts/test-scanner.sh --mount-boundary # Disposable APFS image
Scripts/test-monitoring-model.sh
Scripts/test-window.sh
```

In local M4 tests the packaged window appeared in 0.408–0.419 s. The model sampled capacity at a mean interval of 1.03 s. One warm metadata scan measured 10,000 files in 0.021 s. See the linked benchmark report for workload limits and CPU during writes.

See [architecture](docs/ARCHITECTURE.md), [test and performance evidence](docs/BENCHMARKS.md), [contributor guide](CONTRIBUTING.md), [open tasks](ROADMAP.md), [changelog](CHANGELOG.md) and [support](SUPPORT.md). External-drive, Intel, minimum OS, live optional service removal and accessibility checks still need independent verification.

Maintained by [Kallepalli Guru Vamsi](https://github.com/vamsi061) · [Portfolio](https://vamsi061.github.io/Portfolio/) · [MIT license](LICENSE)
