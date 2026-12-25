import CryptoKit
import Darwin
import Foundation

public struct HuggingFaceModel: Identifiable, Sendable {
    public let url: URL
    public var id: String { url.path }
    public let identifier: String
    public let revisions: [String]
    public let localBytes: Int64?
    public let logicalBytes: Int64?
    public let sharedBlobCount: Int
    public let protection: String?
    fileprivate let fingerprint: Data?
}

public struct HuggingFaceCache: Sendable {
    public let root: URL
    public let tool: URL?
    private let executable: FileVersion?

    public init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let env = ProcessInfo.processInfo.environment
        let base = env["HF_HOME"].flatMap(Self.absolute) ?? env["XDG_CACHE_HOME"].flatMap(Self.absolute)?.appendingPathComponent("huggingface")
            ?? home.appendingPathComponent(".cache/huggingface")
        let root = env["HF_HUB_CACHE"].flatMap(Self.absolute) ?? env["HUGGINGFACE_HUB_CACHE"].flatMap(Self.absolute) ?? base.appendingPathComponent("hub")
        let paths = [home.appendingPathComponent(".local/bin/hf"), URL(fileURLWithPath: "/opt/homebrew/bin/hf"),
                     URL(fileURLWithPath: "/usr/local/bin/hf")]
        let candidate = paths.lazy.map { $0.resolvingSymlinksInPath() }.first { url in
            let prefixes = ["/opt/homebrew/", "/usr/local/", home.appendingPathComponent(".local").path + "/"]
            return prefixes.contains(where: { url.path.hasPrefix($0) }) && url.lastPathComponent == "hf" && Self.version(url) != nil
        }
        self.init(root: root, tool: candidate)
    }

    init(root: URL, tool: URL?) {
        self.root = root
        self.tool = tool
        executable = tool.flatMap(Self.version)
    }

    private static func version(_ url: URL) -> FileVersion? {
        var info = stat()
        guard fstatat(AT_FDCWD, url.path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o002 == 0,
              info.st_uid == 0 || info.st_uid == getuid(), access(url.path, X_OK) == 0 else { return nil }
        return FileVersion(info)
    }

    private static func absolute(_ path: String) -> URL? {
        path.hasPrefix("/") ? URL(fileURLWithPath: path) : nil
    }

    private static func identifier(_ folder: URL) -> String? {
        guard folder.lastPathComponent.hasPrefix("models--") else { return nil }
        let parts = String(folder.lastPathComponent.dropFirst(8)).components(separatedBy: "--")
        guard (1...2).contains(parts.count), parts.allSatisfy({
            $0.range(of: #"\A[A-Za-z0-9_](?:[A-Za-z0-9_.-]*[A-Za-z0-9_])?\z"#, options: .regularExpression) != nil &&
                !$0.contains("..") && !$0.hasSuffix(".git")
        }) else { return nil }
        return "model/" + parts.joined(separator: "/")
    }

    /// Snapshot symlinks are expected, but only to regular blobs inside this very repository.
    /// A partial, linked, shared or unrecognized store remains visible for review.
    private func inspect(_ folder: URL, identifier: String) throws -> HuggingFaceModel {
        let fm = FileManager.default
        var parent = stat(), repo = stat()
        guard fstatat(AT_FDCWD, root.path, &parent, AT_SYMLINK_NOFOLLOW_ANY) == 0,
              fstatat(AT_FDCWD, folder.path, &repo, AT_SYMLINK_NOFOLLOW_ANY) == 0,
              repo.st_mode & S_IFMT == S_IFDIR else {
            throw AIModelError("The cache is unavailable or reached through a symbolic link.")
        }
        var partial = false
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [], errorHandler: { _, _ in
            partial = true
            return false
        }) else { throw AIModelError("Cannot inspect the cached repository.") }
        var revisions = [String]()
        var references = [String: Int]()
        var blobs = Set<String>()
        var seen = Set<FileIdentity>()
        var allocated: Int64 = 0
        var logical: Int64 = 0
        var safe = parent.st_uid == getuid() && repo.st_dev == parent.st_dev && repo.st_uid == getuid() &&
            (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        var checks = [String]()
        func stamp(_ path: String, _ info: stat) -> String {
            "\(path.utf8.count):\(path):\(info.st_dev):\(info.st_ino):\(info.st_gen):\(info.st_mode):\(info.st_size):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)"
        }
        checks.append(stamp(".", repo))
        checks.append("\(parent.st_dev):\(parent.st_ino):\(parent.st_gen)")
        for case let url as URL in walker {
            try Task.checkCancellation()
            var info = stat()
            guard checks.count < 100_000, lstat(url.path, &info) == 0, info.st_dev == repo.st_dev else {
                partial = true
                break
            }
            let path = String(url.path.dropFirst(folder.path.count + 1))
            let parts = path.split(separator: "/")
            checks.append(stamp(path, info))
            if info.st_uid != getuid() || info.st_flags & UInt32(SF_DATALESS) != 0 ||
                !["refs", "blobs", "snapshots", ".no_exist"].contains(parts.first) { safe = false }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                if parts.first == "snapshots", parts.count == 2 {
                    revisions.append(url.lastPathComponent)
                    if url.lastPathComponent.range(of: #"\A[0-9a-f]{40}\z"#, options: .regularExpression) == nil { safe = false }
                }
            case S_IFREG:
                if info.st_nlink != 1 || path.hasSuffix(".incomplete") { safe = false }
                if parts.first == "blobs", parts.count == 2 { blobs.insert(url.path) }
                guard seen.insert(FileIdentity(info)).inserted else { continue }
                guard info.st_size >= 0, info.st_size <= Int64.max - logical, info.st_blocks >= 0,
                      info.st_blocks <= (Int64.max - allocated) / 512 else { throw AIModelError("Cache size exceeds supported limits.") }
                allocated += info.st_blocks * 512
                logical += info.st_size
            case S_IFLNK:
                guard parts.first == "snapshots", parts.count >= 3,
                      let raw = try? fm.destinationOfSymbolicLink(atPath: url.path), !raw.hasPrefix("/") else { safe = false; continue }
                let prefix = String(repeating: "../", count: parts.count - 1) + "blobs/"
                let name = String(raw.dropFirst(prefix.count))
                guard raw.hasPrefix(prefix), !name.contains("/"), !name.isEmpty else { safe = false; continue }
                references[folder.appendingPathComponent("blobs/" + name).path, default: 0] += 1
            default: safe = false
            }
        }
        safe = safe && !partial && !revisions.isEmpty && references.keys.allSatisfy { blobs.contains($0) }
        var hash = SHA256()
        for entry in checks.sorted() { hash.update(data: Data((entry + "\0").utf8)) }
        return HuggingFaceModel(url: folder, identifier: identifier, revisions: revisions.sorted(),
                                localBytes: partial ? nil : allocated, logicalBytes: partial ? nil : logical,
                                sharedBlobCount: references.values.filter { $0 > 1 }.count,
                                protection: safe ? nil : "Protected. Incomplete, linked, shared or unsupported cache layout.",
                                fingerprint: safe ? Data(hash.finalize()) : nil)
    }

    public func models() async throws -> [HuggingFaceModel] {
        let fm = FileManager.default
        let entries: [URL]
        do { entries = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return [] }
        var result = [HuggingFaceModel]()
        for folder in entries {
            try Task.checkCancellation()
            guard let identifier = Self.identifier(folder) else { continue }
            var info = stat()
            guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
            do { result.append(try inspect(folder, identifier: identifier)) }
            catch is CancellationError { throw CancellationError() }
            catch {
                result.append(HuggingFaceModel(url: folder, identifier: identifier, revisions: [], localBytes: nil,
                                               logicalBytes: nil, sharedBlobCount: 0, protection: error.localizedDescription,
                                               fingerprint: nil))
            }
        }
        return result.sorted { $0.identifier < $1.identifier }
    }

    public func delete(_ selected: HuggingFaceModel, confirmation: String) throws -> String {
        guard let tool, let executable, confirmation == selected.identifier else {
            throw AIModelError("The hf CLI and exact repository identifier are required.")
        }
        guard selected.url.deletingLastPathComponent().path == root.path, Self.identifier(selected.url) == selected.identifier,
              let expected = selected.fingerprint else { throw AIModelError("Refresh the cache and review the repository again.") }
        guard try StorageActivitySnapshot.capture(candidates: [selected.url]).protectionReason(for: selected.url) == nil else {
            throw AIModelError("A visible process is using this cached repository.")
        }
        let before = modelFreeSpace(root)
        let process = Process()
        // Even an older CLI performing a broader cache operation can only unlink this repository.
        let profile = """
        (version 1)
        (allow default)
        (deny network* file-write*)
        (allow file-write-unlink (subpath (param "REPO")))
        (allow file-write* (literal "/dev/null"))
        """
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-D", "REPO=" + selected.url.path, "-p", profile, tool.path,
                             "cache", "rm", selected.identifier, "--cache-dir", root.path, "--yes"]
        process.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                               "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1", "PYTHONNOUSERSITE": "1", "PYTHONDONTWRITEBYTECODE": "1"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard try inspect(selected.url, identifier: selected.identifier).fingerprint == expected,
              Self.version(tool) == executable else {
            throw AIModelError("The cached repository or hf executable changed. Refresh and review it again.")
        }
        try Task.checkCancellation()
        try process.run()
        let timer = DispatchSource.makeTimerSource(queue: .global())
        timer.schedule(deadline: .now() + 60)
        timer.setEventHandler { if process.isRunning { process.terminate() } }
        timer.resume()
        defer { timer.cancel() }
        process.waitUntilExit()
        var info = stat()
        let absent = lstat(selected.url.path, &info) != 0 && errno == ENOENT
        let report = (absent ? "Verified removal of \(selected.identifier)." : "The cached repository removal could not be verified.") +
            " " + modelSpaceReport(before: before, after: modelFreeSpace(root))
        guard process.terminationReason == .exit, process.terminationStatus == 0, absent else {
            throw AIModelError("hf cache rm exited with status \(process.terminationStatus). Check CLI support and permissions. " + report)
        }
        return report
    }
}
public enum AIModelFiles {
    public static func isWeight(_ file: URL) -> Bool {
        StorageFileKind.inferred(from: file.lastPathComponent) == .model ||
            ["ggml", "onnx", "tflite", "mlmodel", "h5", "pb", "bin"].contains(file.pathExtension.lowercased()) &&
            (file.pathExtension.lowercased() != "bin" || ["pytorch_model", "ggml-model", "model-"].contains { file.lastPathComponent.hasPrefix($0) })
    }

    /// Shared, content-addressed caches are managed by their owning tool.
    public static func isManaged(_ url: URL, cache: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents.map { $0.lowercased() }
        return url.path.lowercased().hasPrefix(cache.path.lowercased() + "/") || parts.contains(".ollama") || parts.contains { $0.hasPrefix("models--") } ||
            parts.contains("blobs") || parts.contains("snapshots")
    }
}

public struct LocalModelWeight: Sendable, Identifiable {
    public var id: URL { file.url }
    public let file: ScannedFile
    public let source: String
    public let quantizationHint: String?
    public let lastAccess: Date?
    public let protection: String?

    public func possiblyUnused(asOf date: Date) -> Bool {
        guard protection == nil, let lastAccess, let modified = file.modifiedAt else { return false }
        return date.timeIntervalSince(max(lastAccess, modified)) >= 90 * 86_400
    }
}

public struct LocalModelInventory: Sendable {
    public let weights: [LocalModelWeight]
    public let incomplete: Bool
}

public extension AIModelFiles {
    static func source(_ file: URL) -> String {
        let components = file.pathComponents.map { $0.lowercased() }
        if components.contains(where: { [".lmstudio", "lmstudio", "lm-studio", "lm studio"].contains($0) }) { return "LM Studio" }
        if components.contains(where: { ["llama.cpp", "llama-cpp", "llama_cache"].contains($0) }) { return "llama.cpp" }
        if components.contains(where: { [".mlx", "mlx", "mlx-community"].contains($0) }) { return "MLX" }
        if components.contains("gpt4all") { return "GPT4All" }
        if components.contains("jan") { return "Jan" }
        return "Local file"
    }

    static func quantizationHint(_ file: URL) -> String? {
        let name = file.deletingPathExtension().lastPathComponent.uppercased()
        let pattern = #"(?<![A-Z0-9])(?:I?Q[1-8](?:_[0-9A-Z]+){0,2}|BF16|F16|F32|FP16|FP32|INT[48]|[234568]-?BIT)(?![A-Z0-9])"#
        return name.range(of: pattern, options: .regularExpression).map { String(name[$0]) }
    }

    static func modelFolders() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let locations = [".lmstudio/models", ".cache/lm-studio/models", "Library/Application Support/Jan/data/models",
                         "Library/Application Support/nomic.ai/GPT4All", ".cache/llama.cpp", "Library/Caches/llama.cpp",
                         "llama.cpp/models", ".mlx/models", ".cache/mlx", "Models"]
        let custom = ["LLAMA_CACHE", "LM_STUDIO_MODELS", "MLX_MODELS"].compactMap { variable -> URL? in
            guard let path = ProcessInfo.processInfo.environment[variable], path.hasPrefix("/"), path != "/" else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return custom + locations.map { home.appendingPathComponent($0, isDirectory: true) }
    }

    static func inferenceFiles() async -> [ScannedFile] {
        await discover(folders: modelFolders()).weights.map(\.file)
    }

    /// Filter while walking. A directory full of larger unrelated files must not hide a weight shard.
    static func discover(folders: [URL], inventory: [ScannedFile] = [], excluding paths: [String] = []) async -> LocalModelInventory {
        scanFolders(folders, inventory: inventory, excluding: paths)
    }

    private static func scanFolders(_ folders: [URL], inventory: [ScannedFile], excluding paths: [String]) -> LocalModelInventory {
        var incomplete = false
        var seen = Set<FileIdentity>()
        var weights = [LocalModelWeight]()
        let managed = ManagedModelPaths()
        let cache = HuggingFaceCache().root
        func consider(_ url: URL, _ info: stat) {
            guard info.st_mode & S_IFMT == S_IFREG, isWeight(url), !isManaged(url, cache: cache),
                  info.st_blocks >= 0, info.st_blocks <= Int64.max / 512, seen.insert(FileIdentity(info)).inserted else { return }
            let file = ScannedFile(url: url, logicalBytes: info.st_size, allocatedBytes: 512 * info.st_blocks,
                                   modifiedAt: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)))
            let access = info.st_atimespec.tv_sec
            weights.append(LocalModelWeight(file: file, source: source(url), quantizationHint: quantizationHint(url),
                                            lastAccess: access > 0 ? Date(timeIntervalSince1970: Double(access)) : nil,
                                            protection: managed.restriction(url, info)))
        }
        for folder in folders {
            if Task.isCancelled { break }
            let excluded = Set(InventoryPaths.exclusions(paths, for: folder))
            guard !excluded.contains(where: { folder.path == $0 || folder.path.hasPrefix($0 + "/") }) else { continue }
            var root = stat()
            guard fstatat(AT_FDCWD, folder.path, &root, AT_SYMLINK_NOFOLLOW_ANY) == 0 else {
                if errno != ENOENT { incomplete = true }
                continue
            }
            guard root.st_mode & S_IFMT == S_IFDIR,
                  let entries = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [],
                    errorHandler: { _, _ in incomplete = true; return true }) else { incomplete = true; continue }
            for case let url as URL in entries {
                if Task.isCancelled || weights.count >= 10_000 { incomplete = true; break }
                var info = stat()
                if excluded.contains(url.path) { entries.skipDescendants(); continue }
                guard lstat(url.path, &info) == 0, info.st_dev == root.st_dev, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                    incomplete = true
                    entries.skipDescendants()
                    continue
                }
                consider(url, info)
            }
        }
        for file in inventory where isWeight(file.url) {
            if Task.isCancelled || weights.count >= 10_000 { incomplete = true; break }
            var info = stat()
            guard !paths.contains(where: { file.url.path == $0 || file.url.path.hasPrefix($0 + "/") }),
                  fstatat(AT_FDCWD, file.url.path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else { continue }
            consider(file.url, info)
        }
        weights.sort { lhs, rhs in
            lhs.file.logicalBytes == rhs.file.logicalBytes ? lhs.id.path < rhs.id.path : lhs.file.logicalBytes > rhs.file.logicalBytes
        }
        return LocalModelInventory(weights: weights, incomplete: incomplete)
    }
}
