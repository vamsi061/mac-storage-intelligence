import AppKit
import StorageCore
import SwiftUI

private enum AIModelSelection: Identifiable {
    case ollama(OllamaModel), hub(HuggingFaceModel)
    var id: String {
        switch self {
        case .ollama(let model): return model.name
        case .hub(let repo): return repo.identifier
        }
    }
    var location: String {
        switch self {
        case .ollama: return "Local Ollama service · 127.0.0.1:11434"
        case .hub(let repo): return repo.url.path
        }
    }
}

@MainActor
private final class AIModelsState: ObservableObject {
    @Published var tags: [OllamaModel] = []
    @Published var repositories: [HuggingFaceModel] = []
    @Published var inventory: LocalModelInventory?
    @Published var folder: URL?
    @Published var downloadGB = ""
    @Published var refreshID: UUID? = UUID()
    @Published var olderOnly = false
    @Published var apiError: String?
    @Published var cacheError: String?
    @Published var refreshing = false
    @Published var deleting = false
    @Published var selection: AIModelSelection?
    @Published var typed = ""
    @Published var outcome: String?
    @Published var lastRefresh: Date?

    func binding<T>(_ keyPath: ReferenceWritableKeyPath<AIModelsState, T>) -> Binding<T> {
        Binding(get: { self[keyPath: keyPath] }, set: { self[keyPath: keyPath] = $0 })
    }
}

struct AIModelsView: View {
    @ObservedObject var model: StorageModel
    private let ollama = OllamaService()
    private let hub = HuggingFaceCache()
    @StateObject private var state = AIModelsState()

    private var files: [LocalModelWeight] {
        let rows = state.inventory?.weights ?? []
        let now = state.lastRefresh ?? Date()
        return state.olderOnly ? rows.filter { $0.possiblyUnused(asOf: now) } : rows
    }

    private var downloadGuide: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Plan a download").font(.headline)
                TextField("Size in GB", text: state.binding(\.downloadGB)).frame(width: 100)
                    .accessibilityLabel("Expected download size in gigabytes")
                Text("GB")
                Spacer()
            }
            if let gb = Double(state.downloadGB), gb.isFinite, gb > 0,
               let required = Int64(exactly: (gb * 1_000_000_000).rounded(.up)), required > 0 {
                ForEach(model.volumes) { volume in
                    HStack {
                        Text(volume.name).help(volume.id.path)
                        Spacer()
                        if volume.isReadOnly { Text("Read-only") }
                        else if let available = volume.availableBytes, available >= 0 {
                            Text(StorageFormat.size(available) + " free")
                            Text(available < required ? StorageFormat.size(required - available) + " short" :
                                    StorageFormat.size(available - required) + " left")
                                .foregroundStyle(available < required ? Color.orange : Color.primary)
                        } else { Text("Free space unknown") }
                    }
                }
                if model.volumes.isEmpty { Text("No volume measurements available.") }
                Text("Allow extra space for temporary files and unpacking. Volumes can share free space.").font(.caption)
            } else {
                Text("Enter a positive size to compare free space across mounted volumes.").font(.caption)
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan models"
        panel.message = "Include a local or external model library in this view."
        panel.begin { response in
            if response == .OK, let folder = panel.url {
                state.folder = folder
                state.refreshID = UUID()
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let lastRefresh = state.lastRefresh {
                    Text("Updated \(lastRefresh.formatted(date: .abbreviated, time: .standard))").foregroundStyle(.secondary)
                }
                Spacer()
                if state.refreshing || state.deleting { ProgressView().controlSize(.small) }
                Button("Add folder…") { chooseFolder() }.disabled(state.refreshing || state.deleting)
                if state.refreshing && !state.deleting {
                    Button("Cancel") { state.refreshID = nil }
                } else if state.refreshID == nil {
                    Button("Resume monitoring") { state.refreshID = UUID() }.disabled(state.deleting)
                }
            }.padding(.horizontal).padding(.top)
            if let outcome = state.outcome { Text(verbatim: outcome).textSelection(.enabled).padding(.horizontal) }
            List {
                downloadGuide
                Section("Ollama") {
                    if let apiError = state.apiError { Text(verbatim: apiError).foregroundStyle(.secondary) }
                    else if state.tags.isEmpty { Text(state.refreshing ? "Checking local service…" : "No installed models reported.").foregroundStyle(.secondary) }
                    ForEach(state.tags) { tag in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(verbatim: tag.name).font(.headline).textSelection(.enabled)
                                Spacer()
                                Button("Review deletion…") { review(.ollama(tag)) }
                                    .disabled(tag.running != false || state.deleting || state.refreshing)
                            }
                            Text("\(StorageFormat.size(tag.bytes)) reported · \(tag.running.map { $0 ? "Running" : "Not loaded" } ?? "Running status unknown")")
                            let details = [tag.family, tag.parameters, tag.format, tag.quantization].compactMap { $0 }
                            if !details.isEmpty { Text(verbatim: details.joined(separator: " · ")).font(.callout) }
                            if let bytes = tag.allocatedBytes { Text("\(StorageFormat.size(bytes)) allocated including shared blobs") }
                            if let shared = tag.sharedBytes, let exclusive = tag.exclusiveBytes {
                                Text("\(StorageFormat.size(shared)) in shared layers · \(StorageFormat.size(exclusive)) in exclusive layers")
                            } else { Text("Layer sharing unknown. Some storage may be used by other models.") }
                            Text(verbatim: tag.digest).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            Label(assessment(for: .ollama(tag)).classification.label, systemImage: "exclamationmark.triangle")
                                .font(.caption.bold())
                            Text("Restore: " + assessment(for: .ollama(tag)).restoration)
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                }
                Section("Hugging Face Hub") {
                    if let cacheError = state.cacheError { Text(verbatim: cacheError).foregroundStyle(.secondary) }
                    else if state.repositories.isEmpty { Text("No cached repositories found at \(hub.root.path).").foregroundStyle(.secondary) }
                    ForEach(state.repositories) { repo in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(verbatim: repo.identifier).font(.headline).textSelection(.enabled)
                                Spacer()
                                Button("Reveal") { model.reveal(repo.url) }
                                Button("Review deletion…") { review(.hub(repo)) }
                                    .disabled(hub.tool == nil || repo.protection != nil || state.deleting || state.refreshing)
                            }
                            Text("\(repo.revisions.count) cached revisions · \(StorageFormat.size(repo.localBytes)) allocated inside repository")
                            Text("\(StorageFormat.size(repo.logicalBytes)) logical · \(repo.sharedBlobCount) blobs referenced more than once")
                            if repo.identifier.lowercased().hasPrefix("model/mlx-community/") {
                                Text("MLX Community repository").font(.caption)
                            }
                            if let protection = repo.protection { Text(protection).foregroundStyle(.secondary) }
                            Text(verbatim: repo.url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            Label(assessment(for: .hub(repo)).classification.label, systemImage: "exclamationmark.triangle")
                                .font(.caption.bold())
                            Text("Restore: " + assessment(for: .hub(repo)).restoration)
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    }
                    if !state.repositories.isEmpty {
                        Text(hub.tool == nil ? "Repository removal requires an installed hf CLI with cache rm support." :
                            "The hf CLI manages shared blobs across cached revisions and repositories.").foregroundStyle(.secondary)
                    }
                    Text("Deleting a repository removes only the selected cached copies. Shared blobs may remain, so logical size may not be recovered.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Local weights and checkpoints") {
                    if let folder = state.folder {
                        HStack {
                            Text(verbatim: folder.path).textSelection(.enabled)
                            Spacer()
                            Button("Remove from scan") { state.folder = nil; state.refreshID = UUID() }
                                .disabled(state.refreshing || state.deleting)
                        }
                    }
                    if state.inventory?.incomplete == true {
                        Text("Partial results. Some items were unavailable, on a different mount or beyond the 10,000-file limit.")
                            .foregroundStyle(.orange)
                    }
                    Toggle("Show only possible unused files", isOn: state.binding(\.olderOnly))
                    Text("Uses recorded access and modification dates older than 90 days for standalone files. Access dates may be stale or affected by other apps. Filename hints are unverified.")
                        .font(.caption).foregroundStyle(.secondary)
                    if files.isEmpty { Text("No matching weights in the supported folders or largest scanned files.").foregroundStyle(.secondary) }
                    ForEach(files) { weight in
                        let file = weight.file
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(verbatim: file.url.lastPathComponent).font(.headline)
                                Spacer()
                                Button("Reveal") { model.reveal(file.url) }
                                if weight.protection == nil {
                                    Button("Review deletion…") { model.reviewSelection([file.url]) }
                                        .disabled(state.deleting || state.refreshing)
                                }
                            }
                            Text("\(weight.source) · \(file.url.pathExtension.uppercased()) · \(StorageFormat.size(file.logicalBytes)) logical · \(StorageFormat.size(file.allocatedBytes)) allocated")
                            if let hint = weight.quantizationHint { Text("Filename hint · \(hint)") }
                            if let date = weight.lastAccess { Text("Last recorded access \(date.formatted(date: .abbreviated, time: .omitted))") }
                            if let protection = weight.protection { Text(verbatim: protection).foregroundStyle(.secondary) }
                            Text(verbatim: file.url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }.listStyle(.inset)
        }
        .task(id: state.refreshID) {
            while state.refreshID != nil, !Task.isCancelled {
                if !state.deleting, state.selection == nil { await refresh() }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .sheet(item: state.binding(\.selection)) { target in
            VStack(alignment: .leading, spacing: 14) {
                Text("Delete model permanently?").font(.title2.bold())
                Text(verbatim: target.id).font(.headline).textSelection(.enabled)
                Text(verbatim: target.location).foregroundStyle(.secondary).textSelection(.enabled)
                Label(assessment(for: target).classification.label, systemImage: "exclamationmark.triangle").font(.headline)
                Text(verbatim: assessment(for: target).consequences)
                Text(verbatim: assessment(for: target).restoration).foregroundStyle(.secondary).textSelection(.enabled)
                TextField("Type the exact model identifier", text: state.binding(\.typed))
                HStack {
                    Spacer()
                    Button("Cancel") { state.selection = nil }.keyboardShortcut(.cancelAction)
                    Button("Delete model", role: .destructive) {
                        let confirmation = state.typed
                        state.selection = nil
                        state.deleting = true
                        Task { await remove(target, confirmation: confirmation) }
                    }.disabled(state.typed != target.id)
                }
            }.padding(24).frame(width: 510)
        }
    }

    private func review(_ target: AIModelSelection) {
        state.typed = ""
        state.selection = target
    }

    private func assessment(for target: AIModelSelection) -> RecoverabilityAssessment {
        switch target {
        case .ollama(let tag):
            return RecoverabilityPolicy().assessManagedModel(
                identifier: tag.name, restoration: "Run ollama pull \(tag.name) while its registry still hosts it.")
        case .hub(let repo):
            return RecoverabilityPolicy().assessManagedModel(
                identifier: repo.identifier, restoration: "Re-download the required revision with hf download \(repo.identifier.dropFirst(6)).")
        }
    }

    @MainActor private func refresh() async {
        guard !state.refreshing else { return }
        state.refreshing = true
        defer { state.refreshing = false }
        let folders = [state.folder].compactMap { $0 } + AIModelFiles.modelFolders()
        let inventory = model.inventoryResults.flatMap(\.largestFiles)
        let excluded = model.excludedFolders
        async let local = AIModelFiles.discover(folders: folders, inventory: inventory, excluding: excluded)
        async let cached = hub.models()
        do { state.tags = try await ollama.models(); state.apiError = nil }
        catch { if Task.isCancelled { return }; state.tags = []; state.apiError = "Local Ollama service unavailable. " + error.localizedDescription }
        do { state.repositories = try await cached; state.cacheError = nil }
        catch { if Task.isCancelled { return }; state.repositories = []; state.cacheError = "Could not read \(hub.root.path). " + error.localizedDescription }
        let result = await local
        guard !Task.isCancelled else { return }
        state.inventory = result
        state.lastRefresh = Date()
    }

    @MainActor private func remove(_ target: AIModelSelection, confirmation: String) async {
        let detail: String
        let status: String
        do {
            switch target {
            case .ollama(let tag): detail = try await ollama.delete(tag, confirmation: confirmation)
            case .hub(let repo):
                let cache = hub
                detail = try await Task.detached { try cache.delete(repo, confirmation: confirmation) }.value
            }
            status = "Completed"
        } catch {
            detail = error.localizedDescription
            status = "Failed"
        }
        model.recordOperation(action: "Delete model " + target.id, path: target.location, status: status, detail: detail)
        state.outcome = detail
        await refresh()
        state.deleting = false
    }
}
