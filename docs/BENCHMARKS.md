# Local verification for 0.4.0

Test Mac · Mac16,12, Apple M4, 16 GB unified memory, arm64, macOS 27.2.1 (26B131), Apple Swift 6.4.2 with Command Line Tools. The starting checkout was `38fc2f6` (0.3.1). These are individual local observations. Background activity, caching, display state and other builds can change the results.

## Reproduce

Run from the repository root in a logged-in test account with a disposable workspace on APFS. The desktop checks open windows. The optional pip integration uses a temporary test cache. The mount test creates, mounts and detaches a 64 MB sparse image.

```sh
env MSI_TEST_REAL_PIP=1 Scripts/test-scanner.sh
Scripts/test-scanner.sh --mount-boundary
Scripts/test-monitoring-model.sh
Scripts/test-window.sh
Scripts/package-dmg.sh
python3 Scripts/benchmark-app.py
swift Scripts/test-site.swift
```

For a machine without the supported pip interpreter, omit the environment flag. That skips the optional real command inside the pip group. Python is used by the GUI measurement harness only. On a separate Mac with Xcode, also run `swift test -c release`.

## Results

| Check | Observed result |
| --- | --- |
| Standalone release fixtures | **29 passed, 0 skipped, 0 failed**. Baseline ran 24 groups. The runner now includes previously omitted AI, developer tool and selection fixtures, plus duplicate/migration and clone checks. |
| Filesystem and safety | Traversal, sparse allocation, links, protected and inaccessible entries, cancellation, active files, replacement, private test Trash, permanent removal and cache checks passed. Real pip operated only in the disposable cache. |
| APFS | Created a clone with distinct logical identity. Skipped a nested mount from the parent, scanned the mounted image directly and detached it. |
| Model and developer integrations | Mocked Ollama and Docker, local cache and malformed metadata cases. Matched distinct copies and rejected hard-linked, managed, changed or active migration sources. Tested no-overwrite, corruption and cancellation rollback with an injected destination check. |
| Monitoring | Launch scan, nested create, modify, move with rename, deletion, root-level update, dropped-event recovery and an event queued during verification passed. A separate stale-profile check went from 2,050 to 2,049 files after fixture removal. |
| Native UI | Rendered Overview, Storage explorer and Duplicates with the actual SwiftUI window and four disposable files. The harness checks scan completion, window visibility and nonempty screenshots. No automated click-through of every confirmation. |
| Packaging | Confirmed 0.4.0 app, arm64 and x86_64 slices, minimum OS 13.0 in each, strict ad-hoc verification, valid disk image, read-only mount and identical staged and mounted executables. The packaged app reached SwiftUI on the M4. |
| Website | Local WebKit checked horizontal overflow, CSS, image loading, alt attributes and fragment targets at 320, 390, 820 and 1280 px. |
| SwiftPM XCTest | **Unavailable here.** The release test build failed to resolve XCTest. The standalone runner compiles the shared fixture checks directly. Hosted CI, dependency review and CodeQL have not run here. |

## Scan and monitoring measurements

The 10,000-file warm wide-directory fixture took 0.020 s (499,879 files/s) initially and 0.021 s (478,983 files/s) on the final run. The timing excludes creating the fixture. This short metadata scan does not measure cold-disk throughput or hashing speed.

The monitoring harness drives the application model without SwiftUI using 2,048 warm files. CPU is a percentage of one core. Disk counters are process physical I/O, which can be zero on a warm filesystem.

| Measurement | 0.3.1 | 0.4.0 |
| --- | ---: | ---: |
| Duration | 36.33 s | 36.48 s |
| Idle mean CPU | 0.15% | 0.19% |
| Whole-run mean CPU | 0.72% | 0.83% |
| Peak sampled RSS | 20.8 MiB | 21.0 MiB |
| Physical reads / writes | 196,608 / 0 B | 0 / 0 B |
| Capacity mean / longest gap | 1.03 / 1.06 s | 1.03 / 1.06 s |
| Change to updated inventory | 0.78–3.04 s | 1.07–3.06 s |
| Deliberately missed event repaired | 14.02 s | 13.40 s |
| Observed overlapping scans | 0 | 0 |

Final create, modify, move, delete and root changes took 1.07, 3.01, 2.99, 3.06 and 2.98 seconds respectively. There were nine valid capacity samples. The final whole-run peak CPU sample reached 90.72% during this short test. The mean during the file-activity phase was 1.10%. Reconciliation was accelerated to a 35-second period for the test. The normal primary interval is five minutes and can be longer when inactive. The measured repair time depends on where the miss falls in that interval.

## Packaged GUI

The harness launches the app executable with an isolated primary scope of 16 nested folders containing 128 files each. It also runs normal Applications discovery. Startup ends at SwiftUI `onAppear`, before full inventory completion. Sampling begins three seconds later. Each phase has 24 half-second intervals. The changes phase creates or rewrites a nested file each interval. A 100 ms main-queue timer estimates scheduling delay. This is not a frame-rate or input-latency test.

| Measurement | Earlier 0.4.0 build | Final run A | Final run B |
| --- | ---: | ---: | ---: |
| Launch to window | 0.465 s | 0.408 s | 0.419 s |
| Idle mean CPU | 8.41% | 3.10% | 3.35% |
| Changes mean CPU | 8.84% | 10.19% | 9.38% |
| Peak sampled RSS, idle / changes | 139.2 / 139.5 MiB | 117.7 / 105.2 MiB | 115.8 / 109.8 MiB |
| Idle read / write bytes | 11,964,416 / 0 | 2,568,192 / 65,536 | 180,224 / 0 |
| Changes read / write bytes | 114,688 / 0 | 368,640 / 147,456 | 69,632 / 0 |
| Timer delay p95 / max | 12.4 / 38.8 ms | 19.1 / 83.7 ms | 10.8 / 49.2 ms |

The comparison build preceded the dashboard redraw, bundle indexing and trend changes. It was not the original checkout. Idle CPU and memory were lower in both later runs. CPU during writes was higher. Repeat with longer traces before inferring a general performance improvement.

## Limits of this evidence

No physical external SSD, SMB, NFS, WebDAV, FUSE, rclone or Telegram-backed service was used. Mount classification uses fixture inputs. The migration tests exercised real file operations with an injected same-volume destination validator and verified that the production validator refused that destination. No live Ollama, Docker or Hub removal was attempted. No personal files were deleted.

Intel and macOS 13 runtimes, clean-machine installation, a full home under sustained load, crash recovery, VoiceOver, dark appearance and long-term leak behavior remain unverified. The local linker warned about missing Command Line Tools search directories and an Intel slice in the optional Swift compatibility archive. Both app slices linked. Disk image commands also emitted deprecation warnings. The build has no Developer ID signature or notarization. See [installation](INSTALL.md) and [open work](../ROADMAP.md).
