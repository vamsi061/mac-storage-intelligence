import Darwin
import Foundation
#if !STORAGE_FIXTURE_RUNNER
@testable import StorageCore
import XCTest
#endif

enum StorageSafetyChecks {
    static func cloneAccounting(_ root: URL) async throws {
        let source = root.appendingPathComponent("original")
        let clone = root.appendingPathComponent("clone")
        try Data(repeating: 42, count: 128 * 1024).write(to: source)
        guard clonefile(source.path, clone.path, 0) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let scan = try await StorageScanner().scan(root: root)
        let volume = try VolumeService().volume(containing: root)
        guard scan.root.volumeDevice == volume.device, scan.root.fileCount == 2,
              scan.root.logicalBytes == 256 * 1024, scan.skippedDuplicates == 0,
              StorageBreakdown(volume: volume, primaryRoot: nil).recoverableBytes == 0 else {
            throw VolumeChecks.Failure("Clones must retain distinct logical identities without implying recovery.")
        }
        let cases: [(String, Bool, MountKind)] = [
            ("smbfs", false, .network), ("nfs", false, .network), ("webdav", false, .network),
            ("macfuse", true, .virtual), ("rclone", false, .virtual), ("mystery", false, .unknown),
            ("apfs", true, .block)
        ]
        for (type, local, expected) in cases {
            guard MountKind.classify(filesystem: type, source: "/dev/disk8s2", local: local) == expected else {
                throw VolumeChecks.Failure("Incorrect mount classification for " + type)
            }
        }
        guard ScanRootResolver(home: root).validateStoredRoot(root.path + "/child/../").url == nil else {
            throw VolumeChecks.Failure("Traversal accepted in saved scan target.")
        }
    }
}
#if !STORAGE_FIXTURE_RUNNER
final class StorageSafetyTests: XCTestCase {
    func testCloneAndMountClassification() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try await StorageSafetyChecks.cloneAccounting(root)
    }
}
#endif
