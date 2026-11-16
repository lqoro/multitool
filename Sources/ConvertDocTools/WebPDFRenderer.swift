import AppKit
import WebKit
import KitCore

/// Renders web content to a single tall PDF page with WKWebView.
@MainActor
final class WebPDFRenderer: NSObject, WKNavigationDelegate {
    enum Source {
        case url(URL)
        /// An HTML file on disk plus the folder it may read resources from.
        case file(URL, readAccess: URL)
        case html(String)
    }

    private let webView: WKWebView
    private let window: NSWindow
    private var navigation: CheckedContinuation<Void, Error>?
    private var expected: WKNavigation?
    private var expectsBlank = false
    private var timedOut = false

    /// Rules that stop every http(s)/websocket load, for untrusted local documents.
    private static let blockNetworkRules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}}]"#

    private init(width: CGFloat, scriptsEnabled: Bool) {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = scriptsEnabled
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 800), configuration: configuration)
        window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        super.init()
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
    }

    /// PDF data holding the whole page as one tall page `width` points wide.
    /// `scriptsEnabled: false` turns off the page's own JavaScript (ours still runs); `blockNetwork` stops
    /// all web loads. Use both for local documents. `onTruncated` is called if the page was cut at the height cap.
    static func render(_ source: Source, width: CGFloat, timeout: TimeInterval = 60, scriptsEnabled: Bool = true,
                       blockNetwork: Bool = false, onTruncated: (() -> Void)? = nil) async throws -> Data {
        let renderer = WebPDFRenderer(width: width, scriptsEnabled: scriptsEnabled)
        if blockNetwork {
            let list = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "block-network", encodedContentRuleList: blockNetworkRules)
            if let list { renderer.webView.configuration.userContentController.add(list) }
        }
        return try await renderer.run(source, width: width, timeout: timeout, onTruncated: onTruncated)
    }

    private func run(_ source: Source, width: CGFloat, timeout: TimeInterval, onTruncated: (() -> Void)?) async throws -> Data {
        defer { webView.stopLoading() }
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { @MainActor in try await self.load(source) }
                group.addTask { @MainActor in
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    self.timedOut = true
                    self.webView.stopLoading()
                    self.finish(ToolError("The page took too long to load."), for: nil)
                }
                try await group.next()
                group.cancelAll()
            }
        } catch {
            if timedOut { throw ToolError("The page took too long to load.") }
            throw error
        }
        if timedOut { throw ToolError("The page took too long to load.") }
        try Task.checkCancellation()
        try await waitForImages()
        let (height, truncated) = try await contentHeight()
        if truncated { onTruncated?() }
        try Task.checkCancellation()
        webView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.setContentSize(NSSize(width: width, height: height))
        try await Task.sleep(nanoseconds: 150_000_000)
        let configuration = WKPDFConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: width, height: height)
        return try await webView.pdf(configuration: configuration)
    }

    private func load(_ source: Source) async throws {
        try await withTaskCancellationHandler {
            try await loadUnguarded(source)
        } onCancel: {
            Task { @MainActor in
                self.webView.stopLoading()
                self.finish(CancellationError(), for: nil)
            }
        }
    }

    private func loadUnguarded(_ source: Source) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
            navigation = continuation
            if case .html = source { expectsBlank = true }
            switch source {
            case .url(let url): expected = webView.load(URLRequest(url: url))
            case .file(let url, let access): expected = webView.loadFileURL(url, allowingReadAccessTo: access)
            case .html(let html): expected = webView.loadHTMLString(html, baseURL: nil)
            }
        }
    }

    private func waitForImages() async throws {
        for _ in 0..<40 {
            let done = try await webView.evaluateJavaScript("document.readyState === 'complete' && Array.from(document.images).every(i => i.complete)") as? Bool
            if done == true { return }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    private static let maxHeight: Double = 200_000

    /// The page height, and whether it was cut at `maxHeight`.
    private func contentHeight() async throws -> (CGFloat, Bool) {
        let value = try await webView.evaluateJavaScript("Math.max(document.documentElement.scrollHeight, document.body.scrollHeight)")
        let height = (value as? NSNumber)?.doubleValue ?? 0
        guard height > 0 else { throw ToolError("The page has no visible content.") }
        return (CGFloat(min(height, Self.maxHeight)).rounded(.up), height > Self.maxHeight)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // A refused connection can end as a "finished" load of a blank page.
        if !expectsBlank && (webView.url == nil || webView.url?.absoluteString == "about:blank") {
            finish(ToolError("The page could not be reached."), for: navigation)
        } else {
            finish(nil, for: navigation)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(error, for: navigation) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(error, for: navigation) }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let response = navigationResponse.response as? HTTPURLResponse, response.statusCode >= 400, navigationResponse.isForMainFrame {
            decisionHandler(.cancel)
            finish(ToolError("The server answered with error \(response.statusCode)."), for: nil)
        } else {
            decisionHandler(.allow)
        }
    }

    /// `navigation` nil means "whatever is current". Ignores the blank page WebKit loads on its own.
    private func finish(_ error: Error?, for finished: WKNavigation?) {
        if let finished, let expected, finished !== expected { return }
        guard let continuation = navigation else { return }
        navigation = nil
        if let error {
            continuation.resume(throwing: error is CancellationError || error is ToolError ? error : ToolError(error.localizedDescription))
        } else {
            continuation.resume()
        }
    }
}
