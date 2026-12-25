import CryptoKit
import Darwin
import Foundation

/// A review is separate from the inventory because it reads file contents.
public struct DuplicateReview: Sendable {
    public struct Group: Identifiable, Sendable {
        public var id: String { sha256 }
        public let sha256: String
        public let files: [ReviewedFile]
        public var bytesEach: Int64 { files[0].bytes }
        public var containsWeights: Bool { files.contains { AIModelFiles.isWeight($0.url) } }
    }

    public let groups: [Group]
    public let weights: [ReviewedFile]
    public let brokenLinks: [URL]
    public let fileCount: Int
    public let skipped: Int

    public static func scan(_ root: URL, excluding paths: [String] = [],
                            progress: @Sendable (String) -> Void = { _ in }) async throws -> Self {
        let manager = FileManager.default
        let directory = try TrashExecutor.directory(root)
        defer { close(directory) }
        var parent = stat()
        guard root.isFileURL, fstat(directory, &parent) == 0,
              try root.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true else {
            throw AIModelError("Choose a readable local folder.")
        }
        let excluded = Set(InventoryPaths.exclusions(paths, for: root))
        guard !excluded.contains(where: { root.path == $0 || root.path.hasPrefix($0 + "/") }) else {
            throw AIModelError("This folder is excluded in Settings.")
        }
        var skipped = 0
        guard let entries = manager.enumerator(at: root, includingPropertiesForKeys: [],
                                              errorHandler: { _, _ in skipped += 1; return true }) else {
            throw AIModelError("Could not enumerate the selected folder.")
        }

        var files = [ReviewedFile]()
        var weights = [ReviewedFile]()
        var links = [URL]()
        var seenLinks = Set<FileIdentity>()
        var sizes = [Int64: Int]()
        let managed = ManagedModelPaths()
        while let url = entries.nextObject() as? URL {
            try Task.checkCancellation()
            var info = stat()
            if excluded.contains(url.path) || lstat(url.path, &info) != 0 ||
                info.st_dev != parent.st_dev || info.st_flags & UInt32(SF_DATALESS) != 0 {
                entries.skipDescendants()
                skipped += 1
                continue
            }
            switch info.st_mode & S_IFMT {
            case S_IFLNK:
                // Check target existence only. A permission failure is not a broken link.
                var target = stat()
                if stat(url.path, &target) != 0 {
                    if [ENOENT, ENOTDIR, ELOOP].contains(errno) { links.append(url) }
                    else { skipped += 1 }
                }
            case S_IFREG where info.st_size > 0:
                guard info.st_nlink == 1 || seenLinks.insert(FileIdentity(info)).inserted else { continue }
                let isWeight = AIModelFiles.isWeight(url)
                let file = ReviewedFile(url: url, version: FileVersion(info),
                                        copyRestriction: isWeight ? managed.restriction(url, info) : nil)
                files.append(file)
                if isWeight { weights.append(file) }
                sizes[info.st_size, default: 0] += 1
                if files.count % 1000 == 0 { progress("Examined \(files.count) files") }
            default: break
            }
        }

        var byDigest = [String: [ReviewedFile]]()
        let candidates = files.filter { sizes[$0.bytes, default: 0] > 1 }
        for (index, file) in candidates.enumerated() {
            try Task.checkCancellation()
            if index % 100 == 0 || file.bytes > 64 * 1024 * 1024 {
                progress("Checking contents · \(index + 1) of \(candidates.count)")
            }
            do {
                let digest = try file.digest()
                byDigest[digest, default: []].append(file)
            } catch is CancellationError { throw CancellationError() }
            catch { skipped += 1 }
        }

        var groups = [Group]()
        for (hash, matches) in byDigest where matches.count > 1 {
            try Task.checkCancellation()
            // A large scan may have outlived an early match.
            let current = matches.filter { $0.version.matches($0.url) }
            skipped += matches.count - current.count
            if current.count > 1 {
                groups.append(Group(sha256: hash, files: current.sorted { $0.url.path < $1.url.path }))
            }
        }
        return Self(groups: groups.sorted { $0.bytesEach == $1.bytesEach ? $0.id < $1.id : $0.bytesEach > $1.bytesEach },
                    weights: weights.sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes },
                    brokenLinks: links.sorted { $0.path < $1.path }, fileCount: files.count, skipped: skipped)
    }
}

public struct ReviewedFile: Identifiable, Sendable {
    public let url: URL
    public var id: String { url.path }
    public var bytes: Int64 { version.size }
    public var hasHardLinks: Bool { version.links > 1 }
    let version: FileVersion
    public let copyRestriction: String?

    func digest(copyingTo output: FileHandle? = nil) throws -> String {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw TrashExecutor.failure("Read source") }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        guard version.matches(fd) else { throw AIModelError("File changed. Scan the folder again.") }
        let hash = try contentDigest(input, size: bytes, copyingTo: output)
        guard version.matches(fd), version.matches(url) else {
            throw AIModelError("File changed while reading. Scan the folder again.")
        }
        return hash
    }
}

func contentDigest(_ input: FileHandle, size: Int64, copyingTo output: FileHandle? = nil) throws -> String {
    var hash = SHA256()
    var remaining = size
    while remaining > 0 {
        try Task.checkCancellation()
        // Drain any bridged Foundation buffers between chunks, including on multi-GB models.
        try autoreleasepool {
            let count = Int(min(remaining, 1024 * 1024))
            guard let data = try input.read(upToCount: count), !data.isEmpty else {
                throw AIModelError("Unexpected end of file during verification.")
            }
            try output?.write(contentsOf: data)
            hash.update(data: data)
            remaining -= Int64(data.count)
        }
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

struct FileVersion: Equatable, Sendable {
    let identity: FileIdentity
    let generation: UInt32
    let size: Int64
    let links: nlink_t
    let changed: Int
    let nanoseconds: Int

    init(_ info: stat) {
        identity = FileIdentity(info)
        generation = info.st_gen
        size = info.st_size
        links = info.st_nlink
        changed = info.st_ctimespec.tv_sec
        nanoseconds = info.st_ctimespec.tv_nsec
    }

    func matches(_ fd: Int32) -> Bool {
        var info = stat()
        return fstat(fd, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && self == FileVersion(info)
    }

    func matches(_ url: URL) -> Bool {
        var info = stat()
        return fstatat(AT_FDCWD, url.path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 &&
            info.st_mode & S_IFMT == S_IFREG && self == FileVersion(info)
    }
}
