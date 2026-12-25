import AppKit
import SwiftUI
import StorageCore

@main
struct WindowSmoke {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let directory = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Storage Lab")
        let output = URL(fileURLWithPath: CommandLine.arguments[2])
        let manager = FileManager.default
        for (name, length) in [("Checkpoints", 16777216), ("Artwork", 8388608), ("Exports", 4194304), ("Notes", 4096)] {
            let folder = directory.appendingPathComponent(name)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 42, count: length).write(to: folder.appendingPathComponent("sample.data"))
        }
        let suite = "local.msi.window." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let model = StorageModel(defaults: defaults, defaultRoot: directory)
        model.browserLocation = directory
        let host = NSHostingView(rootView: StorageWindow(model: model).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        Task { @MainActor in
            defer { defaults.removePersistentDomain(forName: suite) }
            do {
                for _ in 0..<100 {
                    if model.result != nil && model.selectedVolume != nil { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                guard model.result?.root.fileCount == 4, model.selectedVolume != nil else { throw CocoaError(.fileReadUnknown) }
                for (page, name) in [(Destination.dashboard, "overview"), (.explorer, "explorer"), (.duplicates, "duplicates")] {
                    model.page = page
                    try await Task.sleep(nanoseconds: 900_000_000)
                    host.layoutSubtreeIfNeeded()
                    guard window.isVisible, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw CocoaError(.fileWriteUnknown) }
                    host.cacheDisplay(in: host.bounds, to: rep)
                    let image = NSImage(size: host.bounds.size)
                    image.lockFocus()
                    NSColor.windowBackgroundColor.setFill()
                    host.bounds.fill()
                    rep.draw(in: host.bounds)
                    image.unlockFocus()
                    guard let bytes = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: bytes),
                          let data = bitmap.representation(using: .png, properties: [:]), data.count > 12_000 else { throw CocoaError(.fileWriteUnknown) }
                    try data.write(to: output.appendingPathComponent(name + ".png"))
                    print("PASS rendered " + name)
                }
                app.stop(nil)
            } catch {
                print("FAIL window test: " + error.localizedDescription)
                exit(1)
            }
        }
        app.run()
    }
}
