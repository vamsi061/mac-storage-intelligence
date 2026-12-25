import Foundation
#if !STORAGE_FIXTURE_RUNNER
import XCTest
@testable import StorageCore
#endif

enum AIModelChecks {
    static func run() async throws {
        try await testSharedLayersCountOncePerModelAndStayAfterDelete()
        try await testChangedRunningAndUnconfirmedModelsCannotBeDeleted()
        try await testFailedDeletionPropagates()
        try await testInvalidListingsAndMetadata()
        try await testCacheSafetyAndLocalWeights()
    }
    static func testSharedLayersCountOncePerModelAndStayAfterDelete() async throws {
        let api = MockOllama()
        let service = OllamaService(request: { try await api.call($0) }, manifests: {
            [String(repeating: "a", count: 64): ["first": 10, "common": 25], String(repeating: "b", count: 64): ["common": 25]]
        })
        let rows = try await service.models()
        let selected = rows.first { $0.name == "first:latest" }!
        precondition(selected.sharedBytes == 25)
        precondition(selected.exclusiveBytes == 10)
        let result = try await service.delete(selected, confirmation: selected.name)
        precondition(result.contains("Verified"))
        let remaining = try await service.models()
        precondition(remaining.map(\.name) == ["second:latest"])
    }

    static func testChangedRunningAndUnconfirmedModelsCannotBeDeleted() async throws {
        let api = MockOllama()
        let service = OllamaService(request: { try await api.call($0) }, manifests: { [:] })
        let rows = try await service.models()
        let selected = rows.first!
        precondition(selected.sharedBytes == nil)
        for mode in ["wrong confirmation", "running", "changed", "missing status", "alias running", "error in status", "duplicate"] {
            await api.set(mode)
            do {
                _ = try await service.delete(selected, confirmation: mode == "wrong confirmation" ? "first" : selected.name)
                preconditionFailure("Unexpected deletion")
            } catch {}
        }
        let deletes = await api.deletes
        precondition(deletes == 0)
    }


    static func testInvalidListingsAndMetadata() async throws {
        let api = MockOllama()
        let service = OllamaService(request: { try await api.call($0) }, manifests: {
            [String(repeating: "a", count: 64): ["first": Int64.max, "common": 25],
             String(repeating: "b", count: 64): ["common": 25]]
        })
        let rows = try await service.models()
        precondition(rows.first?.exclusiveBytes == nil)
        precondition(rows.first?.parameters == "7B" && rows.first?.quantization == "Q4_K_M")
        for mode in ["negative", "invalid name", "bad digest", "duplicate"] {
            await api.set(mode)
            do { _ = try await service.models(); preconditionFailure("Invalid tag inventory accepted") } catch {}
        }
        await api.set("error in status")
        let unknown = try await service.models()
        precondition(unknown.allSatisfy { $0.running == nil })
    }

    static func testCacheSafetyAndLocalWeights() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let cache = HuggingFaceCache(root: root, tool: URL(fileURLWithPath: "/usr/bin/false"))
        let folder = root.appendingPathComponent("models--example--example")
        let blobs = folder.appendingPathComponent("blobs")
        let blob = blobs.appendingPathComponent("weights")
        let snapshot = folder.appendingPathComponent("snapshots/" + String(repeating: "a", count: 40))
        try fm.createDirectory(at: blobs, withIntermediateDirectories: true)
        try fm.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("models--bad name"), withIntermediateDirectories: false)
        try Data("sample".utf8).write(to: blob)
        for name in ["a", "b"] {
            try fm.createSymbolicLink(atPath: snapshot.appendingPathComponent(name).path, withDestinationPath: "../../blobs/weights")
        }
        let rows = try await cache.models()
        precondition(rows.count == 1 && rows[0].identifier == "model/example/example")
        precondition(rows[0].logicalBytes == 6 && rows[0].protection == nil && rows[0].sharedBlobCount == 1, String(describing: rows[0]))
        try Data("replaced".utf8).write(to: blob)
        do {
            _ = try cache.delete(rows[0], confirmation: rows[0].identifier)
            preconditionFailure("Changed repository accepted")
        } catch { precondition(error.localizedDescription.contains("changed"), error.localizedDescription) }
        try fm.createSymbolicLink(atPath: snapshot.appendingPathComponent("external").path, withDestinationPath: "/")
        let unsafe = try await cache.models()
        precondition(unsafe[0].protection != nil)
        let external = root.appendingPathComponent("llama.cpp")
        try fm.createDirectory(at: external, withIntermediateDirectories: false)
        let gguf = external.appendingPathComponent("model-Q4_K_M.gguf")
        try Data("model".utf8).write(to: gguf)
        let mlx = external.appendingPathComponent("mlx-community")
        try fm.createDirectory(at: mlx, withIntermediateDirectories: false)
        let tensor = mlx.appendingPathComponent("model.safetensors")
        try Data([42]).write(to: tensor)
        try fm.createSymbolicLink(at: external.appendingPathComponent("link.gguf"), withDestinationURL: gguf)
        let found = await AIModelFiles.discover(folders: [root, external])
        precondition(!found.incomplete && found.weights.count == 2)
        let weight = found.weights[0]
        precondition(weight.quantizationHint == "Q4_K_M" && weight.source == "llama.cpp")
        precondition(weight.file.logicalBytes == 5 && weight.file.allocatedBytes >= 0)
        precondition(!weight.possiblyUnused(asOf: Date()))
        precondition(weight.possiblyUnused(asOf: Date().addingTimeInterval(91 * 86_400)))
        let filtered = await AIModelFiles.discover(folders: [external], excluding: [mlx.path])
        precondition(filtered.weights.map(\.id) == [gguf])
        precondition(AIModelFiles.source(URL(fileURLWithPath: "/Models/MLX/mlx.safetensors")) == "MLX")
        precondition(AIModelFiles.source(URL(fileURLWithPath: "/.lmstudio/models/x.gguf")) == "LM Studio")
    }

    static func testFailedDeletionPropagates() async throws {
        let api = MockOllama()
        let service = OllamaService(request: { try await api.call($0) }, manifests: { [:] })
        let rows = try await service.models()
        let selected = rows.first!
        await api.set("delete failure")
        do { _ = try await service.delete(selected, confirmation: selected.name); preconditionFailure() }
        catch { precondition(error.localizedDescription.contains("503")) }
    }
}

private actor MockOllama {
    var mode = ""
    var deletes = 0
    var deleted = false
    func set(_ mode: String) { self.mode = mode }
    func call(_ request: URLRequest) throws -> (Data, Int) {
        switch request.url?.path {
        case "/api/tags":
            var tags = [["name": "second:latest", "digest": String(repeating: "b", count: 64), "size": 25] as [String: Any]]
            if !deleted {
                tags.insert(["name": "first:latest", "digest": mode == "changed" ? String(repeating: "c", count: 64) : String(repeating: "a", count: 64), "size": 35,
                             "details": ["format": "gguf", "parameter_size": "7B", "quantization_level": "Q4_K_M"]], at: 0)
                if mode == "negative" { tags[0]["size"] = -1 }
                if mode == "bad digest" { tags[0]["digest"] = "bad" }
                if mode == "invalid name" { tags[0]["name"] = "bad/../name; echo" }
                if mode == "duplicate" { tags.append(tags[0]) }
            }
            return (try JSONSerialization.data(withJSONObject: ["models": tags]), 200)
        case "/api/ps":
            if mode == "missing status" { return (Data(), 500) }
            if mode == "error in status" { return (Data(#"{"models":[],"error":"unknown"}"#.utf8), 200) }
            if mode == "alias running" {
                let loaded = [["name": "alias:latest", "digest": "sha256:" + String(repeating: "a", count: 64)]]
                return (try JSONSerialization.data(withJSONObject: ["models": loaded]), 200)
            }
            let running = mode == "running" ? [["name": "first:latest", "digest": String(repeating: "a", count: 64)]] : []
            return (try JSONSerialization.data(withJSONObject: ["models": running]), 200)
        case "/api/delete":
            deletes += 1
            precondition(request.httpMethod == "DELETE")
            let body = try JSONDecoder().decode([String: String].self, from: request.httpBody!)
            precondition(body == ["model": "first:latest"])
            if mode == "delete failure" { return (Data(), 503) }
            deleted = true
            return (Data(), 200)
        default: throw URLError(.badURL)
        }
    }
}

#if !STORAGE_FIXTURE_RUNNER
final class AIModelsTests: XCTestCase {
    func testModels() async throws { try await AIModelChecks.run() }
}
#endif
