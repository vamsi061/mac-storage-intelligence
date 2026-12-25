import StorageCore
import SwiftUI

private enum ReviewTab: String, CaseIterable {
    case duplicates = "Duplicates"
    case broken = "Broken links"
    case weights = "Model migration"
}

private struct CopyRequest: Identifiable {
    let file: ReviewedFile
    let folder: URL
    var id: URL { folder.appendingPathComponent(file.url.lastPathComponent) }
}

@MainActor
private final class ReviewState: ObservableObject {
    @Published var folder: URL?
    @Published var result: DuplicateReview?
    @Published var tab = ReviewTab.duplicates
    @Published var message: String?
    @Published var receipt: ModelMigration.Receipt?
    @Published var request: CopyRequest?
    @Published var operation: Task<Void, Never>?

    private func progress(_ text: String) {
        if operation != nil { message = text }
    }

    func scan(_ root: URL, excluding paths: [String]) {
        folder = root
        result = nil
        receipt = nil
        message = "Examining files…"
        operation = Task {
            defer { operation = nil }
            do {
                result = try await DuplicateReview.scan(root, excluding: paths) { text in
                    Task { @MainActor in self.progress(text) }
                }
                message = nil
            } catch is CancellationError { message = "Review cancelled." }
            catch { message = error.localizedDescription }
        }
    }

    func copy(_ request: CopyRequest, model: StorageModel) {
        self.request = nil
        receipt = nil
        message = "Checking the model and external drive…"
        operation = Task {
            defer { operation = nil }
            let status: String
            let detail: String
            do {
                let copy = try await ModelMigration().copy(request.file, to: request.folder) { text in
                    Task { @MainActor in self.progress(text) }
                }
                status = "Completed"
                detail = "SHA-256 \(copy.sha256). To roll back, select the unchanged original at \(copy.original.path) in your model app."
                receipt = copy
                message = nil
            } catch is CancellationError {
                status = "Cancelled"
                detail = "Copy cancelled. The original is unchanged."
                message = detail
            } catch {
                status = "Failed"
                detail = error.localizedDescription + " The original is unchanged."
                message = detail
            }
            model.recordOperation(action: "Copy model", path: request.id.path, status: status, detail: detail)
        }
    }
}

struct DuplicateReviewView: View {
    @ObservedObject var model: StorageModel
    @StateObject private var state = ReviewState()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let folder = state.folder {
                    Text(verbatim: folder.path).lineLimit(1).truncationMode(.middle).help(folder.path)
                }
                Spacer()
                if let operation = state.operation {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { operation.cancel() }
                } else {
                    if let folder = state.folder {
                        Button("Scan again") { state.scan(folder, excluding: model.excludedFolders) }
                    }
                    Button("Choose folder…") {
                        if let root = chooseDirectory(prompt: "Scan folder") {
                            state.scan(root, excluding: model.excludedFolders)
                        }
                    }.buttonStyle(.borderedProminent)
                }
            }
            if let message = state.message { Text(verbatim: message).textSelection(.enabled) }
            if let result = state.result {
                Text("\(result.fileCount) distinct nonempty files · \(result.skipped) skipped or unavailable")
                    .foregroundStyle(.secondary)
                Picker("Review", selection: $state.tab) {
                    ForEach(ReviewTab.allCases, id: \.self) { tab in
                        Text("\(tab.rawValue) (\(count(tab, result)))").tag(tab)
                    }
                }.pickerStyle(.segmented).labelsHidden()
                switch state.tab {
                case .duplicates: duplicates(result)
                case .broken: broken(result)
                case .weights: weights(result)
                }
            } else if state.operation == nil {
                VStack(spacing: 10) {
                    Image(systemName: "doc.on.doc").font(.system(size: 36)).foregroundStyle(.secondary)
                    Text("Check a local folder").font(.title2.bold())
                    Text("Review duplicates, broken symbolic links and standalone models. The scan reads the contents of same-size files, including hidden files. It stays on one volume and respects your exclusions.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .sheet(item: $state.request) { request in
            VStack(alignment: .leading, spacing: 14) {
                Text("Copy \(StorageFormat.size(request.file.bytes)) to an external drive?").font(.title2.bold())
                Label(request.file.url.path, systemImage: "doc").textSelection(.enabled)
                Label(request.id.path, systemImage: "externaldrive").textSelection(.enabled)
                Text("Only copy a standalone model. Companion files and app settings stay in place. The copy is checked with SHA-256 before it appears under its final name. Failed copies are rolled back.")
                Text("The original stays available for rollback. Copying frees no space on this Mac.").foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel") { state.request = nil }.keyboardShortcut(.cancelAction)
                    Button("Copy and verify") { state.copy(request, model: model) }.keyboardShortcut(.defaultAction)
                }
            }.frame(width: 460).padding(24)
        }
        .onDisappear { state.operation?.cancel() }
    }

    private func count(_ tab: ReviewTab, _ result: DuplicateReview) -> Int {
        switch tab {
        case .duplicates: return result.groups.count
        case .broken: return result.brokenLinks.count
        case .weights: return result.weights.count
        }
    }

    private func duplicates(_ result: DuplicateReview) -> some View {
        List {
            Text("Matching SHA-256 digests cover the full file contents. Hard links count once. APFS clones may share disk space.")
                .foregroundStyle(.secondary)
            if result.groups.isEmpty { Text("No matching file contents found.") }
            ForEach(result.groups) { group in
                Section {
                    ForEach(group.files) { file in
                        HStack {
                            path(file.url)
                            if file.hasHardLinks { Text("Hard linked").foregroundStyle(.secondary) }
                            Button("Reveal") { model.reveal(file.url) }
                        }
                    }
                } header: {
                    Text("\(group.files.count) files · \(StorageFormat.size(group.bytesEach)) each\(group.containsWeights ? " · Model weights" : "")")
                        .help("SHA-256 " + group.sha256)
                }
            }
        }.listStyle(.inset)
    }

    private func broken(_ result: DuplicateReview) -> some View {
        List {
            if result.brokenLinks.isEmpty { Text("No broken symbolic links found.") }
            ForEach(result.brokenLinks, id: \.self) { link in
                HStack {
                    path(link)
                    Button("Show folder") { model.openContainingFolder(of: link) }
                }
            }
        }.listStyle(.inset)
    }

    private func weights(_ result: DuplicateReview) -> some View {
        List {
            Text("Close the model in your app, then copy a standalone file to an external drive. Select the verified copy in your app to use it.")
                .foregroundStyle(.secondary)
            if let receipt = state.receipt {
                Section("Verified copy") {
                    HStack {
                        path(receipt.copy)
                        Button("Reveal copy") { model.reveal(receipt.copy) }
                    }
                    Text("SHA-256 " + receipt.sha256).font(.caption.monospaced()).textSelection(.enabled)
                    HStack {
                        Text("To roll back, select the original again in your model app.")
                        Spacer()
                        Button("Reveal original") { model.reveal(receipt.original) }
                    }
                }
            }
            if result.weights.isEmpty { Text("No model weights found.") }
            ForEach(result.weights) { file in
                HStack {
                    path(file.url)
                    Text(StorageFormat.size(file.bytes))
                    if let reason = file.copyRestriction {
                        Text(verbatim: reason).foregroundStyle(.secondary)
                    } else {
                        Button("Copy to drive…") {
                            if let folder = chooseDirectory(prompt: "Review copy") {
                                state.request = CopyRequest(file: file, folder: folder)
                            }
                        }.disabled(state.operation != nil)
                    }
                }
            }
        }.listStyle(.inset)
    }

    private func path(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: url.lastPathComponent).font(.headline)
            Text(verbatim: url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
    }

    private func chooseDirectory(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}
