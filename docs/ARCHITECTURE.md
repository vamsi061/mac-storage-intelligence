# Application architecture

The Swift package targets macOS 13 and has no third-party Swift dependencies. `StorageCore` contains filesystem code, policies and optional tool adapters. `StorageApp` owns the SwiftUI window, selection state and workflow orchestration. The two fixture entry points in [Tests](../Tests/StorageCoreTests) share checks between XCTest and the standalone Command Line Tools build.

## What the dashboard measures

[VolumeService](../Sources/StorageCore/VolumeService.swift) uses mounted volume metadata and `statfs` to read capacity and user-available blocks. It asks for `ATTR_VOL_SPACEUSED` separately. A missing measurement is unknown. On APFS, the remaining difference can include shared or reserved space. It cannot be assigned to individual snapshots.

[StorageScanner](../Sources/StorageCore/StorageScanner.swift) walks metadata on one device, tracks hard links and keeps logical length separate from allocated blocks. An APFS clone has its own file identity. Two file allocations may overlap in physical storage. [StorageBreakdown](../Sources/StorageCore/ScanScope.swift) excludes nested roots and the app filters by the selected volume's device. The discovery cards describe the monitored inventory across locations. Recovery estimates use eligible measurements. Neither the sum of file allocations nor the sum of free space across APFS volumes measures unique physical bytes.

Mount classification uses filesystem type, local flags and device source. A disk image can also be backed by a block device. SMB, NFS and WebDAV names indicate network mounts. FUSE and rclone names indicate virtual mounts. Unrecognized remote types stay unclassified. No provider, SSD performance or Telegram backing is inferred. Additional local inventory is opt-in. Snapshot enumeration has a read-only helper, without per-snapshot reclaim estimates.

## Scan lifecycle

1. [StorageModel](../Sources/StorageApp/StorageModel.swift) validates the saved scope, falls back to the account home, and schedules a separate Applications scan. A shared [queue](../Sources/StorageApp/InventoryState.swift) serializes full scans. Primary scope and optional mount workers maintain independent coverage and exclusions. Automatic additional workers also exclude designated privacy-sensitive home locations. Primary scans rely on the access macOS grants.
2. [FileSystemEventMonitor](../Sources/StorageCore/FileSystemEventMonitor.swift) translates physical FSEvents paths back to the requested root. The model coalesces paths, rate-limits work and applies [subtree patches](../Sources/StorageCore/ScanResultPatch.swift). Events arriving during verification remain queued. Dropped events, root changes or queue overflow trigger reconciliation. Generation checks discard obsolete results.
3. Foreground reconciliation defaults to five minutes with a 30-second scheduler tick. Inactive or low-power operation reduces work. Additional mounts use longer intervals. Directory data stays approximate between verifications. Cancelling a traversal is cooperative.
4. The selected mount is sampled approximately once per second off the main actor. The list of mounts is refreshed about every ten seconds. Capacity history retains up to 120 samples per volume at least five seconds apart. Completion notifications for testing do not invalidate the views. Folder browsing outside a retained branch uses separate, on-demand reads.

## Content and models

[DuplicateReview](../Sources/StorageCore/DuplicateReview.swift) is an explicit local scan. It skips dataless entries, groups files by size, streams SHA-256 in 1 MiB chunks and rechecks file versions. It never deletes a duplicate. RAM for metadata grows with the number of files. A digest match says nothing about ownership, safe removal or physical savings.

[ModelMigration](../Sources/StorageCore/ModelMigration.swift) checks eligibility, active references and capacity. It creates a private, exclusive temporary file relative to the opened destination folder, syncs, rehashes and publishes with `RENAME_EXCL`. Handled failure removes only the identified temporary file. A disconnect, crash or identity change can leave a partial copy. Runtime settings, companion files and the source remain unchanged.

[Ollama](../Sources/StorageCore/AIModels.swift) uses a loopback endpoint with redirects rejected. It compares tag digests with local manifests when available and rechecks loaded state before deletion. [Hub and local discovery](../Sources/StorageCore/AIModelCache.swift) checks cache metadata, file identities, known paths and explicit folders. Tool-reported sizes, layer references, name hints and access dates are evidence with different reliability. The models screen repeats discovery approximately every minute while visible.

## Destructive operations

[RecoverabilityPolicy](../Sources/StorageCore/RecoverabilityPolicy.swift) limits UI actions. The [selection engine](../Sources/StorageCore/SelectionDeletion.swift) independently checks scope, names, permissions, open references and identities. The preview records a tree of entry stamps. Execution rechecks the tree, stages the target under its original parent, checks again, and either moves it to a private same-device Trash or removes reviewed entries via descriptors. Unexpected changes stop work. A partially erased directory cannot be fully restored. There is no transaction across a batch.

The model, package and Docker adapters use resource-specific operations. Preview and revalidation reduce race windows. Other processes can still change state between a check and a tool action. Tool output, visible processes and filename conventions have limits. Do not run against adversarial or shared writable trees. History in UserDefaults is local user-facing feedback, not a tamper-proof audit log. Available-space deltas can include unrelated activity.

For change verification, see [Benchmarks](BENCHMARKS.md) and [Contributing](../CONTRIBUTING.md).
