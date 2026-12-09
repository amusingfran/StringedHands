import AppKit
import StringHubDesign
import StringHubKit
import SwiftUI
import WebKit

// MARK: EPUB

/// An EPUB, one section at a time. The Rust side opens the zip and reads entries on demand; the web
/// view asks for them through the `epub:` scheme, so nothing is extracted and only the section being
/// read (and its images) is in memory. Our own stylesheet sets SF Pro on the canvas colour; there is
/// no third-party reader script.
struct EPUBPane: NSViewRepresentable {
    let book: EpubBook
    let spine: [String]
    /// 1-based section to show.
    let section: Int
    let dark: Bool
    let invertImages: Bool
    let onSection: (Int) -> Void

    static let scheme = "epub"

    static func url(for zipPath: String) -> URL? {
        let parts = zipPath.split(separator: "#", maxSplits: 1).map(String.init)
        let encoded = parts[0].split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? String($0) }.joined(separator: "/")
        var s = "\(scheme)://book/\(encoded)"
        if parts.count > 1, let f = parts[1].addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) { s += "#\(f)" }
        return URL(string: s)
    }

    @MainActor final class Coordinator: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
        var book: EpubBook
        var spine: [String]
        var onSection: (Int) -> Void
        /// Section requested from SwiftUI (1-based) and the last one reported back.
        var shown = 0
        var reported = 0
        var style = ""

        init(book: EpubBook, spine: [String], onSection: @escaping (Int) -> Void) {
            self.book = book
            self.spine = spine
            self.onSection = onSection
        }

        static func zipPath(_ u: URL) -> String {
            let p = u.path(percentEncoded: false)
            return p.hasPrefix("/") ? String(p.dropFirst()) : p
        }

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            guard let u = task.request.url else { return }
            let path = Self.zipPath(u)
            if let r = book.resource(path: path) {
                task.didReceive(URLResponse(url: u, mimeType: r.mime, expectedContentLength: r.data.count, textEncodingName: r.mime.contains("html") || r.mime.contains("css") ? "utf-8" : nil))
                task.didReceive(r.data)
                task.didFinish()
            } else {
                task.didFailWithError(URLError(.fileDoesNotExist))
            }
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let u = action.request.url else { return decisionHandler(.cancel) }
            if u.scheme == EPUBPane.scheme { return decisionHandler(.allow) }
            // Links out of the book open in the browser, only when the reader clicks them.
            if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(u.scheme ?? "") { NSWorkspace.shared.open(u) }
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
            guard let u = webView.url, let i = spine.firstIndex(of: Self.zipPath(u)) else { return }
            // Report every section that finished loading, whoever asked for it (buttons, contents,
            // a link inside the book).
            shown = i + 1
            if reported != i + 1 {
                reported = i + 1
                onSection(i + 1)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(book: book, spine: spine, onSection: onSection) }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(context.coordinator, forURLScheme: Self.scheme)
        // Nothing leaves the machine: books are local, no cookies or caches are kept.
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.navigationDelegate = context.coordinator
        v.setValue(false, forKey: "drawsBackground")
        v.allowsBackForwardNavigationGestures = false
        return v
    }

    func updateNSView(_ v: WKWebView, context: Context) {
        let c = context.coordinator
        c.onSection = onSection
        let css = Self.css(dark: dark, invertImages: invertImages)
        if c.style != css {
            c.style = css
            let ucc = v.configuration.userContentController
            ucc.removeAllUserScripts()
            ucc.addUserScript(WKUserScript(source: Self.injector(css), injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            if c.shown != 0 { v.evaluateJavaScript(Self.injector(css)) }
        }
        if c.book !== book {
            c.book = book
            c.spine = spine
            c.shown = 0
            c.reported = 0
        }
        let target = min(max(section, 1), max(spine.count, 1))
        if c.shown != target, spine.indices.contains(target - 1), let u = Self.url(for: spine[target - 1]) {
            c.shown = target
            v.load(URLRequest(url: u))
        }
    }

    static func dismantleNSView(_ v: WKWebView, coordinator: Coordinator) {
        v.stopLoading()
        v.configuration.userContentController.removeAllUserScripts()
    }

    /// Adds (or replaces) our stylesheet. Runs in the page's isolated world, so the book's own
    /// scripts (disabled anyway) cannot see it.
    static func injector(_ css: String) -> String {
        let quoted = css.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "`", with: "\\`")
        return """
        (function(){var s=document.getElementById('hub-style');
        if(!s){s=document.createElementNS('http://www.w3.org/1999/xhtml','style');s.id='hub-style';(document.head||document.documentElement).appendChild(s);}
        s.textContent=`\(quoted)`;})();
        """
    }

    static func hex(_ c: RGBA) -> String { String(format: "#%02X%02X%02X", Int(c.r * 255), Int(c.g * 255), Int(c.b * 255)) }

    static func css(dark: Bool, invertImages: Bool) -> String {
        let bg = hex(Tokens.surfaceCanvas.resolved(dark: dark))
        let ink = hex(Tokens.inkPrimary.resolved(dark: dark))
        let muted = hex(Tokens.borderHairline.resolved(dark: dark))
        let link = hex(Tokens.accentPrimary.resolved(dark: dark))
        var s = """
        html{background:\(bg) !important;color-scheme:\(dark ? "dark" : "light")}
        body{font-family:-apple-system,BlinkMacSystemFont,sans-serif !important;font-size:17px !important;line-height:1.55 !important;
          color:\(ink) !important;background:\(bg) !important;max-width:720px !important;margin:0 auto !important;
          padding:28px 40px 96px !important;-webkit-font-smoothing:antialiased;text-rendering:optimizeLegibility}
        body *{font-family:inherit !important;color:inherit !important;background-color:transparent !important}
        pre,code,kbd,samp,pre *,code *{font-family:ui-monospace,SFMono-Regular,monospace !important}
        h1,h2,h3,h4{line-height:1.25 !important;font-weight:600 !important}
        a,a *{color:\(link) !important}
        img,svg,video{max-width:100% !important;height:auto !important}
        table{border-collapse:collapse}td,th{border-color:\(muted) !important}
        hr{border:0;border-top:1px solid \(muted)}
        """
        if dark {
            // Notation in most method books is black on white: keep it readable on the dark canvas.
            s += invertImages
                ? "img{filter:invert(1) hue-rotate(180deg);background:#FFFFFF !important}"
                : "img{background:#FFFFFF !important;border-radius:3px}"
        }
        return s
    }
}

/// Header and pane for an EPUB method: section N of M, previous and next section.
struct EPUBReader: View {
    @Environment(LibraryModel.self) private var lib
    @Environment(\.colorScheme) private var scheme
    @AppStorage("invertPDFInDark") private var invert = true
    let path: String
    let section: Int
    @State private var book: EpubBook?
    @State private var spine: [String] = []
    @State private var current = 1
    @State private var error: String?

    var body: some View {
        Group {
            if let error {
                ReaderMessage(symbol: "book", title: "This EPUB could not be opened.", detail: error)
            } else if let book {
                VStack(spacing: 0) {
                    EPUBPane(book: book, spine: spine, section: current, dark: scheme == .dark, invertImages: invert) { s in
                        current = s
                        lib.setPage(s, of: path, count: spine.count)
                    }
                    Hairline()
                    HStack(spacing: 10) {
                        IconButton(symbol: "chevron.left", label: "Previous section") { go(current - 1) }.disabled(current <= 1)
                        Text("§ \(current) of \(spine.count)").font(.hub(TypeScale.small)).monospacedDigit().foregroundStyle(Tokens.inkMuted.color)
                        IconButton(symbol: "chevron.right", label: "Next section") { go(current + 1) }.disabled(current >= spine.count)
                    }
                    .frame(height: 32)
                    .frame(maxWidth: .infinity)
                }
            } else {
                Color.clear
            }
        }
        .task(id: path) {
            let p = lib.url(path).path
            do {
                let b = try await Task.detached(priority: .userInitiated) { try EpubBook.open(path: p) }.value
                spine = b.spine()
                current = min(max(section, 1), max(spine.count, 1))
                book = b
                error = nil
            } catch {
                self.error = "\(error)"
            }
        }
        .onChange(of: section) { _, s in go(s) }
    }

    private func go(_ s: Int) {
        guard (1...max(spine.count, 1)).contains(s) else { return }
        current = s
    }
}

/// A centred message where a document would be.
struct ReaderMessage: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 10) {
            HubIcon(symbol, size: 30).foregroundStyle(Tokens.inkMuted.color)
            Text(title).font(.hub(TypeScale.body, .semibold))
            Text(detail)
                .font(.hub(TypeScale.body))
                .foregroundStyle(Tokens.inkMuted.color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
