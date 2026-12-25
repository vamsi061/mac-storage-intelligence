// Run with swift Scripts/test-site.swift from the repository root on macOS.
import AppKit
import WebKit

@MainActor
final class SiteTest: NSObject, WKNavigationDelegate {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("docs")
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 780),
                          styleMask: [.titled], backing: .buffered, defer: false)
    var widths = [320, 390, 820, 1280]
    var browser: WKWebView?

    func run() {
        guard !widths.isEmpty else { exit(0) }
        let size = NSSize(width: widths.removeFirst(), height: 780)
        window.setContentSize(size)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        web.navigationDelegate = self
        browser = web
        window.contentView = web
        window.orderFront(nil)
        web.loadFileURL(root.appendingPathComponent("index.html"), allowingReadAccessTo: root)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.evaluateJavaScript("""
        Array.from(document.images).forEach(img => img.loading = 'eager')
        """) { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                webView.evaluateJavaScript("""
                document.documentElement.scrollWidth <= window.innerWidth &&
                document.styleSheets.length > 0 && document.images.length >= 3 &&
                Array.from(document.images).every(img => img.naturalWidth > 0 && img.hasAttribute("alt")) &&
                Array.from(document.querySelectorAll('a[href^="#"]')).every(a => document.getElementById(a.hash.slice(1))) &&
                getComputedStyle(document.querySelector('.hero')).display === 'grid'
                """) { value, error in
                    let width = Int(webView.bounds.width)
                    guard error == nil, value as? Bool == true else {
                        print("FAIL layout, images or anchors at \(width) px", error as Any)
                        exit(1)
                    }
                    print("PASS WebKit at \(width) px")
                    self.run()
                }
            }
        }
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let test = SiteTest()
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { print("Site test timed out"); exit(1) }
    test.run()
    withExtendedLifetime(test) { application.run() }
}
