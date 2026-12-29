import AppKit
import WebKit
import Combine

/// Global debug flags for developer diagnostics. All default to false (off).
enum DebugFlags {
    /// When true, MarkdownWebView writes MarkView-debug-*.html files next to the source document.
    @MainActor static var dumpHTML = false
}

// NSViewController that owns the WKWebView for a single document window.
@MainActor
final class MarkdownWebViewController: NSViewController {

    private(set) var webView: WKWebView!
    private var coordinator: WebViewCoordinator!
    // Exposed so WebViewCoordinator and DocumentWindowController can read it
    var document: MarkdownDocument
    private(set) var currentZoom: Double
    /// Whether formulas are typeset. Takes effect with the next render.
    var typesetsMath: Bool
    /// Whether the page has a formula in it, as of its last load or update.
    private(set) var pageHasMath = false
    var onPageUpdated: (() -> Void)?
    /// The headings of the page and the current one, after a load or update.
    var onOutline: (([OutlineHeading], Int?) -> Void)?
    /// The reader has scrolled to another heading; nil is above the first.
    var onCurrentHeading: ((Int?) -> Void)?

    // See Printing.swift.
    var isPrinting = false
    var printingEnded: ((Bool) -> Void)?
    var postponedByPrinting: (() -> Void)?
    /// Whether the < > , . and arrow keys step through the git history.
    var usesHistoryKeys = false { didSet { sendHistoryKeys() } }
    /// The other file in a comparison of two files, while it is shown.
    private var comparedURL: URL?
    /// Images from the web tell their server that the document was opened, so
    /// a received document gets them only if the user says so, per window.
    private var userAllowedRemoteImages = false
    private var userDeclinedRemoteImages = false
    /// Whether the page's Content-Security-Policy lets it load them.
    private var pageAllowsRemoteImages = true
    /// "Allow unsafe HTML" as it was for the last render.
    private var renderedUnsafeHTML = false
    // The coordinator validates incoming bridge messages against the page's nonce.
    private var page = PageLoad()
    var nonce: String { page.nonce }
    // Cache for live-reload scroll restore (written by bridge, read by DWC)
    var lastScrollY: Double = 0
    private var appearanceCancellable: AnyCancellable?
    // Serves mvimg:// images; its documentDirectory is kept in step with document.
    private let imageHandler = LocalImageSchemeHandler()

    // Find-in-page (Cmd-F). The bar is a native AppKit view overlaid on the web
    // view; the actual searching happens in app.js. nil while the bar is hidden.
    // (internal access so the find logic in FindBar.swift can reach it.)
    var findBar: FindBarView?

    // When non-nil we are viewing a git historical snapshot instead of the live
    // on-disk document text. The live document (and its fileURL/base) is kept for
    // title, relative asset resolution, and "return to current".
    private var historicalOverride: (version: GitVersion, text: String)?

    /// Called by the coordinator when the JS bridge sends a history navigation request
    /// (from arrow keys or < > while reviewing versions).
    var handleHistoryStep: ((Int, Bool) -> Void)?

    /// Back-pointer to the owning DWC, set for windows that support git history navigation
    /// (including the dedicated historical snapshot windows opened via Shift-< etc.).
    weak var owningDocumentWindowController: DocumentWindowController?

    init(document: MarkdownDocument, zoomFactor: Double, typesetsMath: Bool = true) {
        self.document = document
        self.currentZoom = zoomFactor
        self.typesetsMath = typesetsMath
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        coordinator = WebViewCoordinator(viewController: self)
        let config = makeWebViewConfig()
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator

        // Allow Safari Web Inspector attachment (required on macOS 13.3+ / recent Safari
        // for standalone apps using WKWebView). Only enable in debug builds.
        #if DEBUG
        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }
        #endif

        // Enable WKWebView's native magnification gesture.
        // This provides "pinch-to-zoom" as a pure visual / magnifying-glass scale
        // of the current layout (no reflow of fonts, no change to our --zoom CSS var,
        // no impact on shrink-to-fit logic).
        //
        // This is deliberately separate from the menu-driven Cmd+/- zoom (which uses
        // the CSS --zoom variable to change effective font sizes and cause reflow).
        webView.allowsMagnification = true

        // We do NOT add a custom NSMagnificationGestureRecognizer that drives
        // our CSS setZoom(). Doing so caused the exact symptoms reported:
        // - Pinch incorrectly affected font-size/reflow instead of pure visual scale.
        // - Glitchy snapping (especially around text selection).
        // - Effect only after selecting text (likely because selection + our JS
        //   style manipulation or shrink-fit recompute was fighting the gesture).
        //
        // Native magnification is the correct semantic for "pinch like a magnifying
        // glass". It is independent of our reflow zoom and should not depend on
        // text selection state.

        self.view = webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        loadDocument()
        observeAppearance()
    }

    private func observeAppearance() {
        appearanceCancellable = NSApp.publisher(for: \.effectiveAppearance)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                self?.setAppearance(isDark)
            }
    }


    private func makeWebViewConfig() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()

        // Page scripts get no file:// access and no cross-origin reach.
        // Documents are untrusted (they may arrive over the network through
        // ropend); bundled assets come via asset:// and images via mvimg://,
        // neither of which needs these. Set explicitly so a WebKit default
        // change cannot quietly re-enable them.
        config.preferences.setValue(false, forKey: "allowFileAccessFromFileURLs")
        config.setValue(false, forKey: "allowUniversalAccessFromFileURLs")

        // M3: asset:// custom scheme handler for bundled JS/CSS
        config.setURLSchemeHandler(AssetSchemeHandler(), forURLScheme: "asset")

        // mvimg:// custom scheme handler for document-relative local images.
        // (loadHTMLString gives no filesystem read access, so plain file://
        // image paths don't load; rewriteLocalImageSources routes them here.)
        // Confined to the document's directory by LocalImagePolicy.
        imageHandler.documentDirectory = document.fileURL.deletingLastPathComponent()
        config.setURLSchemeHandler(imageHandler, forURLScheme: "mvimg")

        // Code blocks, table headers and the colors of a comparison also on paper.
        config.preferences.shouldPrintBackgrounds = true

        // Bridge
        config.userContentController.add(coordinator, name: "bridge")

        return config
    }

    // MARK: - Loading

    // Large-file threshold: render off the main thread above this character count.
    private static let asyncRenderThreshold = 100_000

    // Once we have done the initial full loadHTMLString, subsequent reloads
    // (Cmd-R, FileWatcher, etc.) use JS to replace only the article content.
    // This keeps the shell (scripts, styles, inspector state) stable and avoids
    // the duplicated head/body garbage that full re-loads can produce in WKWebView.
    private var hasInitialContentLoaded = false

    /// Writes the generated HTML (full document or just the inner body fragment)
    /// next to the source document for easy comparison with what the Web Inspector shows.
    /// Gated by DebugFlags.dumpHTML (off by default).
    private func debugDumpHTML(fullHTML: String? = nil, bodyFragment: String? = nil, sourceURL: URL) {
        let dir = sourceURL.deletingLastPathComponent()
        let ts = Int(Date().timeIntervalSince1970)
        let base = dir.appendingPathComponent("MarkView-debug-\(ts)").path

        if let full = fullHTML {
            let path = base + "-full.html"
            try? full.write(toFile: path, atomically: true, encoding: .utf8)
            NSLog("[MarkView] DEBUG: wrote FULL HTML passed to loadHTMLString → %@", path)
        }
        if let frag = bodyFragment {
            let path = base + "-body.html"
            try? frag.write(toFile: path, atomically: true, encoding: .utf8)
            NSLog("[MarkView] DEBUG: wrote BODY FRAGMENT from renderer → %@", path)
        }
    }

    // MARK: - Local image rewriting
    // Lives in Render/LocalImageRewriter.swift (shared with the iPad target).

    nonisolated static func rewriteLocalImageSources(in body: String, baseDir: URL) -> String {
        LocalImageRewriter.rewriteLocalImageSources(in: body, baseDir: baseDir)
    }

    func loadDocument() {
        dismissBanner()
        renderAndLoad(restoreScrollY: nil)
    }

    func reload(document: MarkdownDocument, restoreScrollY: Double) {
        self.document = document
        dismissBanner()
        renderAndLoad(restoreScrollY: restoreScrollY)
    }

    // MARK: - Git historical snapshots (H1)

    /// True while we are displaying a git historical revision instead of the live
    /// on-disk content of `document`. The live document (and its fileURL) remains
    /// for title, base directory (relative assets), and "return to current".
    var isViewingHistoricalVersion: Bool {
        historicalOverride != nil
    }

    /// Internal for history list reconciliation (DWC). Not for general use.
    var currentHistoricalSnapshot: (version: GitVersion, text: String)? {
        historicalOverride
    }

    /// Switch the view to render the provided historical text (from a git blob)
    /// while keeping the live `document` for identity, title, and baseURL.
    /// Shows the content as a full fresh load. The caller (usually DWC) is
    /// responsible for showing a persistent banner with the "Return" action.
    func enterHistoricalView(_ version: GitVersion, text: String) {
        historicalOverride = (version, text)
        // Historical content is a completely different snapshot; start fresh.
        hasInitialContentLoaded = false
        loadDocument()
    }

    /// Leave historical view and re-render from the live on-disk document text.
    /// The caller re-arms any file watcher and updates UI state (banner, title).
    func exitHistoricalView() {
        guard historicalOverride != nil else { return }
        historicalOverride = nil
        hasInitialContentLoaded = false
        loadDocument()
    }

    // MARK: - Comparison view (H2 basic)

    /// Loads a fully synthetic side-by-side comparison HTML page.
    /// Used for git version diff surfaces; the HTML is self-contained (headers + two
    /// pre-rendered bodies) and does not go through the normal single-document template.
    /// `comparedURL` is the second file, if it is not another version of this one.
    func loadComparisonHTML(_ html: String, baseURL: URL, comparedURL: URL? = nil) {
        hasInitialContentLoaded = false
        self.comparedURL = comparedURL
        pageAllowsRemoteImages = allowsRemoteImages(comparedWith: comparedURL)
        imageHandler.documentDirectory = document.fileURL.deletingLastPathComponent()
        imageHandler.comparedDirectory = comparedURL?.deletingLastPathComponent()
        webView.loadHTMLString(html, baseURL: baseURL)
    }

    /// Called when leaving a comparison view; the caller will typically trigger a
    /// normal document (or historical) reload immediately after.
    func exitComparisonView() {
        // Nothing special to unwind yet (no override state); the caller reloads content.
    }

    // MARK: - Documents from other computers

    private func isReceived(comparedWith other: URL?) -> Bool {
        [document.fileURL, other].compactMap { $0?.deletingLastPathComponent() }
            .contains { LocalImagePolicy.isInRopendSpool($0) }
    }

    func classify(link: URL) -> LinkAction {
        LinkClassifier.classify(
            url: link, documentURL: document.fileURL, received: isReceived(comparedWith: comparedURL))
    }

    func allowsRemoteImages(comparedWith other: URL?) -> Bool {
        userAllowedRemoteImages || !isReceived(comparedWith: other)
    }

    /// Offers to load the images from the web that the page was not allowed to.
    private func offerRemoteImages() {
        guard !pageAllowsRemoteImages, !userDeclinedRemoteImages else { return }
        let hasSome = "Array.from(document.images).some(i => /^https?:/i.test(i.src))"
        webView.evaluateJavaScript(hasSome) { [weak self] result, _ in
            guard let self, result as? Bool == true, !self.pageAllowsRemoteImages else { return }
            self.showBanner(
                "Images from the web were not loaded: they could tell the sender that you opened this document.",
                style: .info, autoDismiss: false,
                action: ("Load Images", { [weak self] in self?.loadRemoteImages() }),
                onClose: { [weak self] in self?.userDeclinedRemoteImages = true })
        }
    }

    func loadRemoteImages() {
        userAllowedRemoteImages = true
        dismissBanner()
        if let owner = owningDocumentWindowController { owner.rerender() } else { rerender() }
    }

    /// Renders the document again after a change in how, keeping the place.
    func rerender() {
        renderAndLoad(restoreScrollY: lastScrollY)
    }

    // Render HTML (potentially off-thread for large files), then load into webView.
    private func renderAndLoad(restoreScrollY: Double?) {
        let doc      = document
        let math     = typesetsMath
        let baseDir  = doc.fileURL.deletingLastPathComponent()
        let unsafe   = SettingsStore.shared.allowsUnsafeHTML(in: baseDir)
        comparedURL = nil
        // The policy on images is part of the page: a change needs a new one.
        let remoteImages = allowsRemoteImages(comparedWith: nil)
        // Nor can a page be updated that is still loading: its scripts may not be there.
        let isUpdate = hasInitialContentLoaded && !webView.isLoading && pageAllowsRemoteImages == remoteImages
        pageAllowsRemoteImages = remoteImages
        page.begin(updatingInPlace: isUpdate)
        let generation = page.generation
        renderedUnsafeHTML = unsafe
        imageHandler.documentDirectory = baseDir
        imageHandler.comparedDirectory = nil

        // Effective source for this render (may be a git historical snapshot).
        let sourceText = historicalOverride?.text ?? doc.text

        @Sendable func render() -> String {
            let rendered = MarkdownRenderer.render(
                text: sourceText, fileType: doc.fileType, allowUnsafeHTML: unsafe, math: math)
            return Self.rewriteLocalImageSources(in: rendered, baseDir: baseDir)
        }

        if sourceText.count > Self.asyncRenderThreshold {
            // Off-main render for large files (cmark-gfm work).
            Task.detached(priority: .userInitiated) {
                let body = render()
                await MainActor.run { [weak self] in
                    guard let self, self.page.generation == generation else { return }
                    self.show(body: body, math: math, updatingInPlace: isUpdate, restoreScrollY: restoreScrollY)
                }
            }
        } else {
            show(body: render(), math: math, updatingInPlace: isUpdate, restoreScrollY: restoreScrollY)
        }
    }

    private func show(body: String, math: Bool, updatingInPlace: Bool, restoreScrollY: Double?) {
        // Use the *directory* containing the .md as baseURL (not the .md file itself).
        // Using the file URL as base can cause the WebContent process to try to
        // "open" the .md file as a subresource (leading to the "Cannot open file"
        // errors in the inspector). The directory still resolves relative
        // images/links correctly.
        let baseURL = document.fileURL.deletingLastPathComponent()
        let html = updatingInPlace ? nil : HTMLTemplate.build(
            body: body, settings: SettingsStore.shared, zoomFactor: currentZoom, nonce: nonce, math: math,
            remoteImages: pageAllowsRemoteImages)
        if DebugFlags.dumpHTML {
            debugDumpHTML(fullHTML: html, bodyFragment: body, sourceURL: document.fileURL)
        }

        if let html {
            if let y = restoreScrollY { coordinator.pendingScrollRestore = y }
            webView.loadHTMLString(html, baseURL: baseURL)
            hasInitialContentLoaded = true
            showEncodingBannerIfNeeded(for: document)
        } else {
            // Stable update path: only replace the article inner content.
            webView.evaluateJavaScript("replaceDocumentContent(\"\(body.jsEscaped())\", \(math))") { _, _ in
                if let y = restoreScrollY { self.restoreScroll(y) }
                self.reapplyFindIfActive()
                self.pageDidUpdate()
            }
        }
    }

    /// Called when a page, or new content for it, is in place.
    func pageDidUpdate() {
        sendHistoryKeys()
        webView.evaluateJavaScript("typeof hasMath === 'function' && hasMath()") { [weak self] result, _ in
            self?.pageHasMath = result as? Bool ?? false
            self?.onPageUpdated?()
        }
        // The comparison page has no outline.
        webView.evaluateJavaScript("typeof outline === 'function' ? outline() : null") { [weak self] result, _ in
            let (headings, current) = OutlineHeading.parse(result)
            self?.onOutline?(headings, current)
        }
        offerRemoteImages()
    }

    private func sendHistoryKeys() {
        guard isViewLoaded else { return }
        // The comparison page has no such function: there are no steps there.
        webView.evaluateJavaScript(
            "typeof setHistoryKeys === 'function' && setHistoryKeys(\(usesHistoryKeys))", completionHandler: nil)
    }

    private func showEncodingBannerIfNeeded(for doc: MarkdownDocument) {
        if doc.usedLossyEncoding {
            showBanner(
                "\(doc.displayTitle) contains invalid UTF-8 and was decoded with a lossy fallback.",
                style: .warning, autoDismiss: true
            )
        }
    }

    // MARK: - Bridge calls (Swift -> JS)

    func setZoom(_ factor: Double) {
        currentZoom = factor
        webView.evaluateJavaScript("setZoom(\(factor))", completionHandler: nil)
    }

    // Visual magnification (pinch / magnifying glass zoom).
    // Independent of the CSS reflow zoom (currentZoom / --zoom).
    var magnification: CGFloat {
        webView.magnification
    }

    func setMagnification(_ factor: CGFloat) {
        webView.magnification = factor
    }

    func captureScrollPosition(completion: @escaping @MainActor (Double) -> Void) {
        webView.evaluateJavaScript("window.scrollY") { result, _ in
            let y = (result as? Double) ?? 0
            Task { @MainActor in completion(y) }
        }
    }

    func restoreScroll(_ y: Double) {
        webView.evaluateJavaScript("restoreScroll(\(y))", completionHandler: nil)
    }

    // MARK: - Comparison (file-to-file) live scroll capture/restore
    // The comparison HTML uses two independent overflow:auto panes (#left-pane, #right-pane)
    // rather than the normal document scroll. These helpers talk directly to them.

    func captureComparisonScrolls(completion: @escaping @MainActor (Double, Double) -> Void) {
        let js = """
        (function(){
          const l = document.getElementById('left-pane');
          const r = document.getElementById('right-pane');
          return {left: l ? l.scrollTop : 0, right: r ? r.scrollTop : 0};
        })();
        """
        webView.evaluateJavaScript(js) { result, _ in
            var ly: Double = 0
            var ry: Double = 0
            if let d = result as? [String: NSNumber] {
                ly = d["left"]?.doubleValue ?? 0
                ry = d["right"]?.doubleValue ?? 0
            } else if let d = result as? [String: Double] {
                ly = d["left"] ?? 0
                ry = d["right"] ?? 0
            }
            Task { @MainActor in completion(ly, ry) }
        }
    }

    /// Goes to the next (1) or previous (-1) change of a comparison.
    func stepChange(_ delta: Int) {
        webView.evaluateJavaScript("stepChange(\(delta))", completionHandler: nil)
    }

    func restoreComparisonScrolls(left: Double, right: Double) {
        // Setting scrollTop will fire the 'scroll' listeners the comparison template
        // installs for its custom scrollbar thumbs, so they should track.
        let js = """
        (function(){
          const lp = document.getElementById('left-pane');
          const rp = document.getElementById('right-pane');
          if (lp) lp.scrollTop = \(left);
          if (rp) rp.scrollTop = \(right);
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    func applySettings(_ settings: SettingsStore) {
        let json = settings.cssVariablesJSON()
        webView.evaluateJavaScript("applySettings(\(json))", completionHandler: nil)
    }

    /// Whether the settings now call for a different page, not just another style.
    var needsRerenderForSettings: Bool {
        renderedUnsafeHTML != SettingsStore.shared.allowsUnsafeHTML(in: document.fileURL.deletingLastPathComponent())
    }

    func setAppearance(_ isDark: Bool) {
        // CSS variables + mermaid re-render happen in JS; no full document reload needed.
        let mode = isDark ? "dark" : "light"
        webView.evaluateJavaScript("setAppearance('\(mode)')", completionHandler: nil)
    }

    func scrollToAnchor(_ slug: String) {
        webView.evaluateJavaScript("scrollToAnchor(\(PageBridge.jsString(slug)))", completionHandler: nil)
    }

    func scrollToHeading(_ index: Int) {
        webView.evaluateJavaScript("scrollToHeading(\(index))", completionHandler: nil)
    }

    // Manual reload support (e.g. Cmd-R) so the user can force a re-render
    // while keeping the window and Web Inspector open.
    func reloadCurrentDocument() {
        let url = document.fileURL
        do {
            let fresh = try MarkdownDocument(url: url)
            reload(document: fresh, restoreScrollY: lastScrollY)
        } catch {
            showBanner("Reload failed: \(error.localizedDescription)", style: .error, autoDismiss: true)
        }
    }
}

// Safe escaping for injecting an HTML fragment as a JS string literal from Swift.
private extension String {
    func jsEscaped() -> String {
        return self
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
