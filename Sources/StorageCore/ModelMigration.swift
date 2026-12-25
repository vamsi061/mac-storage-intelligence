import Darwin
import Foundation

struct ManagedModelPaths {
    private let cache = HuggingFaceCache().root
    private let stores = ["OLLAMA_MODELS", "HF_HOME", "HF_HUB_CACHE", "HUGGINGFACE_HUB_CACHE",
                          "LM_STUDIO_MODELS", "LLAMA_CACHE", "MLX_MODELS"]
        .compactMap { ProcessInfo.processInfo.environment[$0] }
        .filter { $0.hasPrefix("/") }
        .map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path.lowercased() }

    func managed(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return AIModelFiles.isManaged(url, cache: cache) ||
            stores.contains { path == $0 || path.hasPrefix($0 + "/") } ||
            url.pathComponents.contains {
                let name = $0.lowercased()
                return name.hasPrefix(".") || name.hasSuffix(".app") ||
                    ["library", "ollama", "huggingface", "lm-studio", "lmstudio", "lm studio",
                     "llama_cache", "gpt4all", "manifests"].contains(name)
            }
    }

    func restriction(_ url: URL, _ info: stat) -> String? {
        guard AIModelFiles.isWeight(url), !managed(url) else { return "Managed or protected location" }
        guard info.st_uid == getuid(), info.st_nlink == 1 else { return "Shared file or different owner" }
        guard url.lastPathComponent.range(of: #"-\d+-of-\d+"#, options: .regularExpression) == nil else {
            return "Part of a split model"
        }
        return nil
    }
}

public struct ModelMigration: Sendable {
    public struct Receipt: Sendable {
        public let original: URL
        public let copy: URL
        public let sha256: String
    }

    private let checkVolume: @Sendable (URL, Int32, dev_t) throws -> Void

    public init() {
        checkVolume = { folder, fd, source in
            let values = try URL(fileURLWithPath: folder.path).resourceValues(
                forKeys: [.volumeIsInternalKey, .volumeIsLocalKey, .volumeIsReadOnlyKey, .volumeURLKey])
            var info = stat(), mount = stat()
            guard values.volumeIsInternal == false, values.volumeIsLocal == true, values.volumeIsReadOnly == false,
                  try VolumeService().volume(containing: folder).mountKind == .block,
                  let root = values.volume, root.deletingLastPathComponent().path == "/Volumes",
                  lstat(root.path, &mount) == 0, fstat(fd, &info) == 0,
                  info.st_dev == mount.st_dev, info.st_dev != source else {
                throw AIModelError("Choose a writable folder on a different, local external drive.")
            }
        }
    }

    // Allow the copy and rollback paths to run in disposable, same-volume test folders.
    init(checkVolume: @escaping @Sendable (URL, Int32, dev_t) throws -> Void) {
        self.checkVolume = checkVolume
    }

    private func validate(_ file: ReviewedFile) throws {
        var info = stat()
        guard file.version.matches(file.url), lstat(file.url.path, &info) == 0 else {
            throw AIModelError("The original changed. Review it again.")
        }
        if let reason = ManagedModelPaths().restriction(file.url, info) { throw AIModelError(reason) }
        var pid: Int32 = 0
        let bytes = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, file.url.path, 0, &pid, Int32(MemoryLayout.size(ofValue: pid)))
        guard bytes == 0 else {
            throw AIModelError("The file is in use or activity could not be checked. Close the model before copying.")
        }
    }

    /// Stage privately, flush and re-read the entire copy before atomically publishing its final name.
    /// The source is only ever opened read-only. No runtime settings or symlinks are changed.
    public func copy(_ file: ReviewedFile, to folder: URL,
                     progress: @Sendable (String) -> Void = { _ in }) async throws -> Receipt {
        try Task.checkCancellation()
        try validate(file)
        guard folder.isFileURL, !ManagedModelPaths().managed(folder) else {
            throw AIModelError("Choose a normal folder outside managed stores.")
        }
        let parent = try TrashExecutor.directory(folder)
        defer { close(parent) }
        try checkVolume(folder, parent, file.version.identity.device)
        guard let free = TrashExecutor.available(parent), free >= file.bytes else {
            throw AIModelError("Could not confirm enough free space for \(file.bytes) bytes.")
        }
        let name = file.url.lastPathComponent
        var existing = stat()
        guard fstatat(parent, name, &existing, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT else {
            throw AIModelError("The destination already exists or is inaccessible. Choose another folder.")
        }
        let temporary = ".msi-\(UUID().uuidString).partial"
        let fd = openat(parent, temporary, O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW | O_RDWR, 0o600)
        guard fd >= 0 else { throw TrashExecutor.failure("Create temporary copy") }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? output.close() }
        func ownsTemporary() -> Bool {
            var handle = stat(), path = stat()
            return fstat(fd, &handle) == 0 && fstatat(parent, temporary, &path, AT_SYMLINK_NOFOLLOW) == 0 &&
                FileIdentity(handle) == FileIdentity(path) && path.st_nlink == 1
        }
        do {
            progress("Copying and hashing the original…")
            let hash = try file.digest(copyingTo: output)
            try output.synchronize()
            try output.seek(toOffset: 0)
            var written = stat()
            guard fstat(fd, &written) == 0, written.st_size == file.bytes else {
                throw AIModelError("Copy size verification failed.")
            }
            progress("Verifying the external copy…")
            let verified = try contentDigest(output, size: file.bytes)
            try validate(file)
            try Task.checkCancellation()
            var current = stat(), pinned = stat()
            guard hash == verified, FileVersion(written).matches(fd), ownsTemporary(),
                  fstat(parent, &pinned) == 0, lstat(folder.path, &current) == 0,
                  FileIdentity(pinned) == FileIdentity(current) else {
                throw AIModelError("The copy or its destination changed during verification.")
            }
            guard renameatx_np(parent, temporary, parent, name, UInt32(RENAME_EXCL)) == 0 else {
                throw TrashExecutor.failure("Publish verified copy without replacing any file")
            }
            return Receipt(original: file.url, copy: folder.appendingPathComponent(name), sha256: hash)
        } catch {
            guard ownsTemporary(), unlinkat(parent, temporary, 0) == 0 else {
                throw AIModelError(error.localizedDescription + " Could not confirm rollback. Inspect \(folder.appendingPathComponent(temporary).path).")
            }
            throw error
        }
    }
}
