import CryptoKit
import Darwin
import Foundation

struct AIModelError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

public struct OllamaModel: Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let digest: String
    public let bytes: Int64
    public let running: Bool?
    public let format: String?
    public let family: String?
    public let parameters: String?
    public let quantization: String?
    public let sharedBytes: Int64?
    public let exclusiveBytes: Int64?
    public let allocatedBytes: Int64?
    fileprivate let measuredStore: URL?
}

private final class LocalOllamaConnection: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 30
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: LocalOllamaConnection(), delegateQueue: nil)
    }()
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

func modelFreeSpace(_ url: URL?) -> Int64? {
    guard let url else { return nil }
    return try? VolumeService().volume(containing: url).availableBytes
}

func modelSpaceReport(before: Int64?, after: Int64?) -> String {
    guard let before, let after else { return "The model volume’s free-space change is unknown." }
    return "Observed volume free-space change: \(after - before) bytes (before \(before), after \(after)). Other disk activity can affect this measurement."
}

public struct OllamaService: Sendable {
    typealias LayerMap = [String: [String: Int64]]
    typealias Request = @Sendable (URLRequest) async throws -> (Data, Int)
    private let request: Request
    private let manifests: @Sendable () -> LayerMap
    private let store: URL?
    private static let responseLimit = 8 * 1024 * 1024

    public init() {
        let path = ProcessInfo.processInfo.environment["OLLAMA_MODELS"]
        let store = path.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ollama/models")
        self.store = store
        manifests = { Self.readManifests(store.appendingPathComponent("manifests")) }
        request = { request in
            let (bytes, response) = try await LocalOllamaConnection.session.bytes(for: request)
            var data = Data()
            for try await byte in bytes {
                guard data.count < Self.responseLimit else {
                    bytes.task.cancel()
                    throw AIModelError("The Ollama response exceeded the inventory limit.")
                }
                data.append(byte)
            }
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    init(request: @escaping Request, manifests: @escaping @Sendable () -> LayerMap) {
        self.request = request
        self.manifests = manifests
        store = nil
    }

    private struct Details: Decodable {
        let format: String?
        let family: String?
        let parameter_size: String?
        let quantization_level: String?
    }
    private struct Tag: Decodable {
        let name: String
        let digest: String
        let size: Int64
        let details: Details?
    }
    private struct Loaded: Decodable { let name: String; let digest: String }
    private struct Listing<Entry: Decodable>: Decodable { let models: [Entry]; let error: String? }
    private struct Descriptor: Decodable { let digest: String; let size: Int64 }
    private struct Manifest: Decodable { let config: Descriptor; let layers: [Descriptor] }

    private static func digestKey(_ value: String) -> String? {
        let key = value.hasPrefix("sha256:") ? String(value.dropFirst(7)) : value
        guard key.utf8.count == 64, key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return key
    }

    private static func validName(_ value: String) -> Bool {
        guard value.utf8.count <= 512 else { return false }
        // The name is also displayed in recovery instructions. Reject ambiguous paths and option-like names.
        return value.range(of: #"\A(?:[A-Za-z0-9][A-Za-z0-9_.-]*(?::[0-9]+)?/)?(?:[A-Za-z0-9][A-Za-z0-9_.-]*/)?[A-Za-z0-9][A-Za-z0-9_.-]*(?::[A-Za-z0-9][A-Za-z0-9_.-]*)?\z"#,
                           options: .regularExpression) != nil
    }

    private static func detail(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 80,
              value.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        return value
    }

    private static func readManifests(_ root: URL) -> LayerMap {
        guard let paths = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [:] }
        var result = LayerMap()
        for case let url as URL in paths {
            if Task.isCancelled { break }
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? file.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...4_194_304).contains(info.st_size),
                  let data = try? file.read(upToCount: Int(info.st_size)), data.count == info.st_size,
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { continue }
            var layers = [String: Int64]()
            var valid = true
            for layer in manifest.layers + [manifest.config] {
                guard layer.size >= 0, let key = digestKey(layer.digest),
                      layers[key] == nil || layers[key] == layer.size else { valid = false; break }
                layers[key] = layer.size
            }
            if valid {
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                result[digest] = layers
            }
        }
        return result
    }

    private func allocation(_ layers: [String: Int64]?) -> Int64? {
        guard let store, let layers else { return nil }
        var total: Int64 = 0
        var seen = Set<FileIdentity>()
        for (key, size) in layers {
            let path = store.appendingPathComponent("blobs/sha256-" + key)
            var info = stat()
            guard lstat(path.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size == size,
                  info.st_blocks >= 0, info.st_blocks <= (Int64.max - total) / 512 else { return nil }
            if seen.insert(FileIdentity(info)).inserted { total += 512 * info.st_blocks }
        }
        return total
    }

    private func call(_ endpoint: String, payload: String? = nil) async throws -> Data {
        var query = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/" + endpoint)!)
        if let payload {
            query.httpMethod = "DELETE"
            query.setValue("application/json", forHTTPHeaderField: "Content-Type")
            query.httpBody = try JSONEncoder().encode(["model": payload])
        }
        let (data, status) = try await request(query)
        guard (200..<300).contains(status) else { throw AIModelError("Ollama returned HTTP \(status).") }
        guard data.count <= Self.responseLimit else { throw AIModelError("Ollama response too large.") }
        return data
    }

    private func tags() async throws -> [Tag] {
        let listing = try JSONDecoder().decode(Listing<Tag>.self, from: await call("tags"))
        var names = Set<String>()
        guard listing.error == nil, listing.models.allSatisfy({
            Self.validName($0.name) && $0.size >= 0 && Self.digestKey($0.digest) != nil && names.insert($0.name.lowercased()).inserted
        }) else { throw AIModelError("Ollama returned invalid or ambiguous model identifiers or sizes.") }
        return listing.models
    }

    private func running() async throws -> [Loaded] {
        let listing = try JSONDecoder().decode(Listing<Loaded>.self, from: await call("ps"))
        guard listing.error == nil, listing.models.allSatisfy({ Self.validName($0.name) && Self.digestKey($0.digest) != nil })
        else { throw AIModelError("Invalid Ollama running status.") }
        return listing.models
    }

    public func models() async throws -> [OllamaModel] {
        let tags = try await tags()
        let loaded = try? await running()
        let layers = manifests()
        try Task.checkCancellation()
        var complete = true
        var references = [String: Int]()
        var sizes = [String: Int64]()
        for tag in tags {
            guard let key = Self.digestKey(tag.digest), let blobs = layers[key] else { complete = false; break }
            var total: Int64 = 0
            for (id, size) in blobs {
                guard size >= 0, size <= Int64.max - total, sizes[id] == nil || sizes[id] == size else {
                    complete = false
                    break
                }
                total += size
                sizes[id] = size
                references[id, default: 0] += 1
            }
        }
        return tags.map { tag in
            let key = Self.digestKey(tag.digest)
            let blobs = key.flatMap { layers[$0] }
            let totals = complete ? blobs?.reduce(into: (exclusive: Int64(0), shared: Int64(0))) { total, blob in
                if references[blob.key] == 1 { total.exclusive += blob.value }
                else { total.shared += blob.value }
            } : nil
            return OllamaModel(name: tag.name, digest: tag.digest, bytes: tag.size,
                               running: loaded.map { $0.contains { $0.name.lowercased() == tag.name.lowercased() || Self.digestKey($0.digest) == key } },
                               format: Self.detail(tag.details?.format), family: Self.detail(tag.details?.family),
                               parameters: Self.detail(tag.details?.parameter_size), quantization: Self.detail(tag.details?.quantization_level),
                               sharedBytes: totals?.shared, exclusiveBytes: totals?.exclusive, allocatedBytes: allocation(blobs),
                               measuredStore: blobs == nil ? nil : store)
        }
    }

    public func delete(_ selected: OllamaModel, confirmation: String) async throws -> String {
        guard confirmation == selected.name else { throw AIModelError("Type the exact model identifier.") }
        guard selected.running == false else { throw AIModelError("Refresh and review the running status.") }
        let current = try await tags()
        guard let model = current.first(where: { $0.name == selected.name }),
              model.digest == selected.digest, model.size == selected.bytes else {
            throw AIModelError("The model changed or disappeared. Refresh and review it again.")
        }
        let before = modelFreeSpace(selected.measuredStore)
        let loaded = try await running()
        guard !loaded.contains(where: {
            $0.name.lowercased() == model.name.lowercased() || Self.digestKey($0.digest) == Self.digestKey(model.digest)
        }) else { throw AIModelError("The model is running.") }
        try Task.checkCancellation()
        var failure: String?
        do {
            let response = try await call("delete", payload: model.name)
            if !response.isEmpty {
                guard let object = try JSONSerialization.jsonObject(with: response) as? [String: Any], object.isEmpty
                else { throw AIModelError("Ollama did not acknowledge deletion.") }
            }
        } catch { failure = error.localizedDescription }
        let remaining = try? await tags()
        let absent = remaining.map { !$0.contains { $0.name.lowercased() == model.name.lowercased() } }
        let verification = absent == true ? "Verified removal of \(model.name)." :
            (absent == false ? "Model still listed." : "Could not verify the updated inventory.")
        let report = verification + " " + modelSpaceReport(before: before, after: modelFreeSpace(selected.measuredStore))
        if let failure { throw AIModelError(failure + " " + report) }
        guard absent == true else { throw AIModelError(report) }
        return report
    }
}
