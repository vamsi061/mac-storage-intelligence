import Foundation
#if !STORAGE_FIXTURE_RUNNER
import XCTest
@testable import StorageCore
#endif

enum DuplicateReviewChecks {
    static func run() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("Review-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let destination = root.appendingPathComponent("external", isDirectory: true)
        let managed = root.appendingPathComponent("models--sample", isDirectory: true)
        let excluded = root.appendingPathComponent("ignored", isDirectory: true)
        for folder in [destination, managed, excluded] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        let original = root.appendingPathComponent("model.gguf")
        let match = root.appendingPathComponent("another.onnx")
        let broken = root.appendingPathComponent("broken")
        let blocked = managed.appendingPathComponent("private.safetensors")
        let payload = Data(repeating: 7, count: 1_048_589)
        try payload.write(to: original)
        try payload.write(to: match)
        try payload.write(to: excluded.appendingPathComponent("duplicate"))
        try Data(repeating: 0, count: payload.count).write(to: blocked)
        try fm.linkItem(at: match, to: root.appendingPathComponent("alias.onnx"))
        try fm.createSymbolicLink(at: broken, withDestinationURL: root.appendingPathComponent("absent"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked"), withDestinationURL: original)
        try fm.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)

        let review = try await DuplicateReview.scan(root, excluding: [excluded.path])
        precondition(review.groups.count == 1 && review.groups[0].files.count == 2 && review.groups[0].containsWeights)
        precondition(review.fileCount == 3 && review.brokenLinks == [broken] && review.weights.count == 3)
        let source = review.weights.first { $0.url == original }!
        let shared = review.weights.first { $0.hasHardLinks }!
        let cached = review.weights.first { $0.url == blocked }!
        precondition(shared.copyRestriction != nil && cached.copyRestriction != nil && source.copyRestriction == nil)
        let local = ModelMigration(checkVolume: { _, _, _ in })
        for item in [shared, cached] {
            do { _ = try await local.copy(item, to: destination); preconditionFailure("Protected file copied") }
            catch {}
        }
        do { _ = try await ModelMigration().copy(source, to: destination); preconditionFailure("Same volume accepted") }
        catch {}
        let openFile = try FileHandle(forReadingFrom: original)
        do { _ = try await local.copy(source, to: destination); preconditionFailure("Open model copied") }
        catch {}
        try openFile.close()
        let final = destination.appendingPathComponent(original.lastPathComponent)
        let sentinel = Data("unrelated".utf8)
        do {
            _ = try await local.copy(source, to: destination) { _ in try? sentinel.write(to: final) }
            preconditionFailure("Replaced a concurrent file")
        } catch {}
        let existing = try Data(contentsOf: final)
        let contents = try fm.contentsOfDirectory(atPath: destination.path)
        precondition(existing == sentinel && contents == [final.lastPathComponent])
        try fm.removeItem(at: final)
        let cancelled = Task {
            try await local.copy(source, to: destination) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancelled copy was published")
        } catch is CancellationError {}
        let remaining = try fm.contentsOfDirectory(atPath: destination.path)
        precondition(remaining.isEmpty)
        do {
            _ = try await local.copy(source, to: destination) { _ in
                // Damage the staged file after all bytes have been written, before readback.
                if let partial = try? FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil).first,
                   let size = try? partial.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                   size == payload.count {
                    try? Data(repeating: 8, count: payload.count).write(to: partial)
                }
            }
            preconditionFailure("Published a corrupt copy")
        } catch {}
        let afterCorruption = try fm.contentsOfDirectory(atPath: destination.path)
        precondition(afterCorruption.isEmpty)
        let receipt = try await local.copy(source, to: destination)
        let copiedBytes = try Data(contentsOf: final)
        let originalBytes = try Data(contentsOf: original)
        precondition(receipt.sha256 == review.groups[0].sha256 && copiedBytes == payload && originalBytes == payload)
        try fm.removeItem(at: final)
        try sentinel.write(to: original)
        do { _ = try await local.copy(source, to: destination); preconditionFailure("Stale selection accepted") }
        catch {}
        precondition(!fm.fileExists(atPath: final.path))
    }
}

#if !STORAGE_FIXTURE_RUNNER
final class DuplicateReviewTests: XCTestCase {
    func testIntegrity() async throws { try await DuplicateReviewChecks.run() }
}
#endif
