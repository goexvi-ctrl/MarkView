import SwiftUI
import WebKit

// Command surface for the toolbar: holds the web view, per-document zoom
// (persisted via Remembered.zoom), and JS-side setting updates.
@MainActor
final class WebViewProxy: ObservableObject {

    private(set) weak var webView: WKWebView?
    private var documentKey: DocumentKey?
    private(set) var currentZoom: Double = 1.0
    private var isPrinting = false
    /// Whether the page has a formula in it.
    @Published var pageHasMath = false
    /// The headings of the page, and the one the reader is at.
    @Published var headings: [OutlineHeading] = []
    @Published var currentHeading: Int?

    func attach(webView: WKWebView, fileURL: URL?) {
        self.webView = webView
        if let fileURL {
            let key = DocumentKey(url: fileURL)
            documentKey = key
            currentZoom = Remembered.zoom[key] ?? 1.0
        }
    }

    func zoomIn()    { setZoom(min(3.0, currentZoom + 0.1)) }
    func zoomOut()   { setZoom(max(0.5, currentZoom - 0.1)) }
    func zoomReset() { setZoom(1.0) }

    private func setZoom(_ factor: Double) {
        currentZoom = factor
        webView?.evaluateJavaScript("setZoom(\(factor))", completionHandler: nil)
        if let documentKey {
            Remembered.zoom[documentKey] = factor
        }
    }

    func applySettings() {
        let json = SettingsStore.shared.cssVariablesJSON()
        webView?.evaluateJavaScript("applySettings(\(json))", completionHandler: nil)
    }

    func scrollToHeading(_ index: Int) {
        webView?.evaluateJavaScript("scrollToHeading(\(index))", completionHandler: nil)
    }

    /// Shows the print sheet, which can also save or share a PDF. print.js and
    /// the print part of theme.css prepare the page.
    func printPage(title: String) {
        guard let webView, !isPrinting else { return }
        isPrinting = true
        webView.callAsyncJavaScript("await preparePrint()", in: nil, in: .page) { [weak self] _ in
            let info = UIPrintInfo.printInfo()
            info.jobName = title
            let formatter = webView.viewPrintFormatter()
            formatter.perPageContentInsets = UIEdgeInsets(top: 54, left: 54, bottom: 54, right: 54)
            let controller = UIPrintInteractionController()
            controller.printInfo = info
            controller.printFormatter = formatter
            let finish: UIPrintInteractionController.CompletionHandler = { _, _, _ in
                webView.evaluateJavaScript("finishPrint()", completionHandler: nil)
                self?.isPrinting = false
            }
            // On the iPad the sheet is a popover and needs a place to point at:
            // under the toolbar, at the right.
            let anchor = CGRect(x: webView.bounds.maxX - 60, y: webView.safeAreaInsets.top, width: 1, height: 1)
            let isShown = UIDevice.current.userInterfaceIdiom == .phone
                ? controller.present(animated: true, completionHandler: finish)
                : controller.present(from: anchor, in: webView, animated: true, completionHandler: finish)
            if !isShown { finish(controller, false, nil) }
        }
    }

    func presentFind() {
        webView?.findInteraction?.presentFindNavigator(showingReplace: false)
    }
}

// WKWebView host. Mirrors the macOS MarkdownWebViewController pipeline:
// render via MarkdownRenderer -> LocalImageRewriter -> HTMLTemplate, load
// with the document's directory as baseURL, asset:// + mvimg:// scheme
// handlers, and the nonce-validated JS bridge.
struct PadWebView: UIViewRepresentable {

    let text: String
    let fileType: MarkdownDocument.FileType
    let fileURL: URL?
    let allowUnsafeHTML: Bool
    let math: Bool
    let proxy: WebViewProxy
    // When set (tab context), the position is restored on creation and kept
    // updated from JS scroll events, so switching tabs preserves the place.
    let scrollY: Binding<Double>?
    let onEvent: (PadWebEvent) -> Void

    /// --color-canvas-default in theme.css.
    static let pageColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x0d / 255, green: 0x11 / 255, blue: 0x17 / 255, alpha: 1) : .white
    }

    func makeCoordinator() -> PadWebCoordinator {
        PadWebCoordinator(onEvent: onEvent)
    }

    func makeUIView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(AssetSchemeHandler(), forURLScheme: "asset")
        // Confined to the document's directory by LocalImagePolicy.
        config.setURLSchemeHandler(coordinator.imageHandler, forURLScheme: "mvimg")
        config.preferences.shouldPrintBackgrounds = true
        config.userContentController.add(coordinator, name: "bridge")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = coordinator
        webView.isFindInteractionEnabled = true
        // Until the page is there, and beyond its ends.
        webView.isOpaque = false
        webView.backgroundColor = Self.pageColor
        webView.scrollView.backgroundColor = Self.pageColor
        #if DEBUG
        webView.isInspectable = true
        #endif

        proxy.attach(webView: webView, fileURL: fileURL)
        coordinator.webView = webView
        coordinator.currentDark = context.environment.colorScheme == .dark
        coordinator.onScroll = { [scrollY] y in scrollY?.wrappedValue = y }
        coordinator.onMath = { [weak proxy] found in proxy?.pageHasMath = found }
        coordinator.onOutline = { [weak proxy] headings, current in
            proxy?.headings = headings
            proxy?.currentHeading = current
        }
        coordinator.onCurrentHeading = { [weak proxy] in proxy?.currentHeading = $0 }
        coordinator.load(
            text: text, fileType: fileType, fileURL: fileURL,
            allowUnsafeHTML: allowUnsafeHTML, math: math, zoom: proxy.currentZoom,
            restoreScroll: scrollY?.wrappedValue ?? 0
        )
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onScroll = { [scrollY] y in scrollY?.wrappedValue = y }
        if coordinator.loadedText != text || coordinator.loadedAllowUnsafeHTML != allowUnsafeHTML
            || coordinator.loadedMath != math {
            coordinator.load(
                text: text, fileType: fileType, fileURL: fileURL,
                allowUnsafeHTML: allowUnsafeHTML, math: math, zoom: proxy.currentZoom,
                restoreScroll: coordinator.lastScrollY
            )
        }
        let dark = context.environment.colorScheme == .dark
        if coordinator.currentDark != dark {
            coordinator.currentDark = dark
            coordinator.applyAppearance()
        }
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: PadWebCoordinator) {
        // The user content controller retains its handlers; break the cycle.
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "bridge")
    }
}

@MainActor
final class PadWebCoordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {

    weak var webView: WKWebView?
    // Serves mvimg:// images; documentDirectory is set on every load.
    let imageHandler = LocalImageSchemeHandler()
    private let onEvent: (PadWebEvent) -> Void

    // Nonce regenerated on each load; incoming bridge messages must echo it.
    private(set) var nonce = ""
    private(set) var loadedText: String?
    private(set) var loadedAllowUnsafeHTML = false
    private(set) var loadedMath = true
    private var documentURL: URL?
    var currentDark = false
    var lastScrollY: Double = 0
    var onScroll: ((Double) -> Void)?
    var onMath: ((Bool) -> Void)?
    var onOutline: (([OutlineHeading], Int?) -> Void)?
    var onCurrentHeading: ((Int?) -> Void)?
    private var pendingScrollRestore: Double = 0

    // Large-file threshold: render off the main thread above this character count.
    private static let asyncRenderThreshold = 100_000

    init(onEvent: @escaping (PadWebEvent) -> Void) {
        self.onEvent = onEvent
    }

    // MARK: - Loading

    func load(
        text: String,
        fileType: MarkdownDocument.FileType,
        fileURL: URL?,
        allowUnsafeHTML: Bool,
        math: Bool,
        zoom: Double,
        restoreScroll: Double = 0
    ) {
        guard let webView else { return }
        loadedText = text
        loadedAllowUnsafeHTML = allowUnsafeHTML
        loadedMath = math
        documentURL = fileURL
        pendingScrollRestore = restoreScroll

        let newNonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        nonce = newNonce
        let baseDir = fileURL?.deletingLastPathComponent()
        imageHandler.documentDirectory = baseDir

        if text.count > Self.asyncRenderThreshold {
            Task.detached(priority: .userInitiated) {
                let rendered = MarkdownRenderer.render(
                    text: text, fileType: fileType, allowUnsafeHTML: allowUnsafeHTML, math: math
                )
                let body = baseDir.map {
                    LocalImageRewriter.rewriteLocalImageSources(in: rendered, baseDir: $0)
                } ?? rendered
                await MainActor.run { [weak self] in
                    guard let self, self.nonce == newNonce else { return }
                    let html = HTMLTemplate.build(
                        body: body, settings: SettingsStore.shared,
                        zoomFactor: zoom, nonce: newNonce, math: math, remoteImages: true
                    )
                    self.webView?.loadHTMLString(html, baseURL: baseDir)
                }
            }
        } else {
            let rendered = MarkdownRenderer.render(
                text: text, fileType: fileType, allowUnsafeHTML: allowUnsafeHTML, math: math
            )
            let body = baseDir.map {
                LocalImageRewriter.rewriteLocalImageSources(in: rendered, baseDir: $0)
            } ?? rendered
            let html = HTMLTemplate.build(
                body: body, settings: SettingsStore.shared,
                zoomFactor: zoom, nonce: newNonce, math: math, remoteImages: true
            )
            webView.loadHTMLString(html, baseURL: baseDir)
        }
    }

    func applyAppearance() {
        let mode = currentDark ? "dark" : "light"
        webView?.evaluateJavaScript("setAppearance('\(mode)')", completionHandler: nil)
    }

    private func scrollToAnchor(_ slug: String) {
        webView?.evaluateJavaScript("scrollToAnchor(\(PageBridge.jsString(slug)))", completionHandler: nil)
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        if navigationAction.navigationType == .other ||
           navigationAction.navigationType == .reload {
            return .allow
        }
        let docURL = documentURL ?? URL(fileURLWithPath: "/untitled.md")
        handle(action: LinkClassifier.classify(url: url, documentURL: docURL, received: false))
        return .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if pendingScrollRestore != 0 {
            let y = pendingScrollRestore
            pendingScrollRestore = 0
            webView.evaluateJavaScript("restoreScroll(\(y))", completionHandler: nil)
        }
        // Sync mermaid + data-color-scheme with the current appearance; the
        // CSS itself already follows prefers-color-scheme.
        if currentDark { applyAppearance() }
        webView.evaluateJavaScript("hasMath()") { [weak self] result, _ in
            self?.onMath?(result as? Bool ?? false)
        }
        webView.evaluateJavaScript("outline()") { [weak self] result, _ in
            let (headings, current) = OutlineHeading.parse(result)
            self?.onOutline?(headings, current)
        }
    }

    // MARK: - Link actions
    // `received` is false throughout: ropend runs only on the Mac.

    private func handle(action: LinkAction) {
        switch action {
        case .anchor(let slug):
            scrollToAnchor(slug)
        case .openMarkdown(let url):
            onEvent(.openMarkdown(url))
        case .openExternal(let url):
            UIApplication.shared.open(url)
        case .openWithDefaultApp(let url), .showInFinder(let url):
            onEvent(.banner("Only Markdown and text files can be opened here (\(url.lastPathComponent))."))
        case .notFound(let message), .refused(let message):
            onEvent(.banner(message))
        }
    }

    // MARK: - WKScriptMessageHandler (JS -> Swift bridge)

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard
            let body = message.body as? [String: Any],
            let msgNonce = body["nonce"] as? String,
            msgNonce == nonce,
            let type = body["type"] as? String
        else { return }

        let payload = body["payload"] as? [String: Any] ?? [:]
        switch type {
        case "openLink":
            if let href = payload["href"] as? String {
                // Fragment-only links must be caught before URL resolution
                // because resolving against a base loses the anchor-only signal.
                if href.hasPrefix("#") {
                    scrollToAnchor(String(href.dropFirst()))
                } else {
                    let docURL = documentURL ?? URL(fileURLWithPath: "/untitled.md")
                    if let url = URL(string: href, relativeTo: docURL)?.standardized {
                        handle(action: LinkClassifier.classify(url: url, documentURL: docURL, received: false))
                    }
                }
            }
        case "copyCode":
            if let text = payload["text"] as? String {
                UIPasteboard.general.string = text
            }
        case "scrollPosition":
            if let y = payload["y"] as? Double {
                lastScrollY = y
                onScroll?(y)
            }
        case "currentHeading":
            if let index = payload["index"] as? Int { onCurrentHeading?(index >= 0 ? index : nil) }
        default:
            break  // domReady, historyStep (git-only) are ignored on iPad
        }
    }
}
