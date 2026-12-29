import CoreGraphics
import Foundation
import Combine

enum CodeViewMode: String, CaseIterable {
    case scroll = "scroll"
    case shrink = "shrink"
}

enum AppTheme: String, CaseIterable {
    case system = "system"
    case light  = "light"
    case dark   = "dark"
}

// Observable settings store backed by UserDefaults.
// All open windows observe and update live.
@MainActor
final class SettingsStore: ObservableObject {

    static let shared = SettingsStore()

    private let ud = UserDefaults.standard

    @Published var bodyFont: String {
        didSet { ud.set(bodyFont, forKey: "bodyFont") }
    }
    @Published var codeFont: String {
        didSet { ud.set(codeFont, forKey: "codeFont") }
    }
    @Published var defaultFontSize: Int {
        didSet { ud.set(defaultFontSize, forKey: "defaultFontSize") }
    }
    @Published var defaultCodeMode: CodeViewMode {
        didSet { ud.set(defaultCodeMode.rawValue, forKey: "defaultCodeMode") }
    }
    @Published var appTheme: AppTheme {
        didSet { ud.set(appTheme.rawValue, forKey: "appTheme") }
    }
    @Published var allowUnsafeHTML: Bool {
        didSet { ud.set(allowUnsafeHTML, forKey: "allowUnsafeHTML") }
    }
    @Published var maxRecentDocuments: Int {
        didSet { ud.set(maxRecentDocuments, forKey: "maxRecentDocuments") }
    }
    /// Show the persistent blue "Comparison view (read-only)" banner while in a
    /// side-by-side diff. Off by default; the two panes + titlebar "x" already make
    /// the mode (and how to leave it) obvious.
    @Published var showComparisonBanner: Bool {
        didSet { ud.set(showComparisonBanner, forKey: "showComparisonBanner") }
    }
    /// When true, opening a file adds it as a tab to the frontmost window instead of
    /// spawning a separate window. With no windows open it always opens in its own
    /// window. Off by default (each file gets its own window, the historical behavior).
    @Published var openFilesInTabs: Bool {
        didSet { ud.set(openFilesInTabs, forKey: "openFilesInTabs") }
    }

    /// Whether scrolling one side of a comparison scrolls the other too.
    @Published var scrollsSidesTogether: Bool {
        didSet { ud.set(scrollsSidesTogether, forKey: "scrollsSidesTogether") }
    }

    /// Whether a new window has the outline sidebar: as it was last set in any.
    @Published var showsOutline: Bool {
        didSet { ud.set(showsOutline, forKey: "showsOutline") }
    }

    /// Width of the outline sidebar, as last dragged in any window.
    var outlineWidth: Double {
        get { max(150, ud.object(forKey: "outlineWidth") as? Double ?? 220) }
        set { ud.set(newValue, forKey: "outlineWidth") }
    }

    private init() {
        bodyFont           = ud.string(forKey: "bodyFont") ?? ""
        codeFont           = ud.string(forKey: "codeFont") ?? "SF Mono"
        let stored         = ud.integer(forKey: "defaultFontSize")
        defaultFontSize    = stored > 0 ? stored : 14
        defaultCodeMode    = CodeViewMode(rawValue: ud.string(forKey: "defaultCodeMode") ?? "") ?? .scroll
        appTheme           = AppTheme(rawValue: ud.string(forKey: "appTheme") ?? "") ?? .system
        allowUnsafeHTML    = ud.bool(forKey: "allowUnsafeHTML")
        let storedRecent   = ud.integer(forKey: "maxRecentDocuments")
        maxRecentDocuments = storedRecent > 0 ? storedRecent : 20
        showComparisonBanner = ud.bool(forKey: "showComparisonBanner")  // defaults to false
        openFilesInTabs      = ud.bool(forKey: "openFilesInTabs")       // defaults to false
        showsOutline         = ud.bool(forKey: "showsOutline")          // defaults to false
        scrollsSidesTogether = ud.object(forKey: "scrollsSidesTogether") as? Bool ?? true
    }

    // CSS font-family values
    var bodyFontCSS: String {
        bodyFont.isEmpty ? "-apple-system, BlinkMacSystemFont, sans-serif" : "\"\(bodyFont)\", sans-serif"
    }
    var codeFontCSS: String {
        codeFont.isEmpty ? "\"SF Mono\", \"Fira Mono\", monospace" : "\"\(codeFont)\", monospace"
    }

    // JSON for applySettings() bridge call
    func cssVariablesJSON() -> String {
        let values = [
            "bodyFont": bodyFontCSS,
            "codeFont": codeFontCSS,
            "baseFontSize": "\(defaultFontSize)px",
            "defaultCodeMode": defaultCodeMode.rawValue,
        ]
        // Cannot fail: strings only.
        return String(decoding: try! JSONSerialization.data(withJSONObject: values), as: UTF8.self)
    }

    /// The "Allow unsafe HTML" setting for one document. It is meant for files
    /// the user trusts, so not for those ropend received from another host.
    func allowsUnsafeHTML(in documentDirectory: URL) -> Bool {
        allowUnsafeHTML && !LocalImagePolicy.isInRopendSpool(documentDirectory)
    }
}

/// What the user chose for individual documents.
@MainActor
enum Remembered {
    static let zoom = DocumentMemory<Double>(key: "ZoomMemory", field: "zoom")
    /// Present and false: dollar signs are not math in this document.
    static let math = DocumentMemory<Bool>(key: "MathMemory", field: "math")
    /// NSStringFromRect of the window's frame.
    static let windowFrame = DocumentMemory<String>(key: "WindowFrameMemory", field: "frame")
}

/// Where a document's window goes.
enum WindowFrame {

    /// Whether a window with this saved frame can be reached: the display it
    /// was on may be gone. Enough of the title bar must be on a screen.
    static func isUsable(_ frame: CGRect, on screens: [CGRect]) -> Bool {
        guard frame.width >= 300, frame.height >= 200 else { return false }
        let titleBar = CGRect(x: frame.minX, y: frame.maxY - 28, width: frame.width, height: 28)
        return screens.contains { screen in
            let seen = screen.intersection(titleBar)
            return seen.width >= 100 && seen.height >= 14
        }
    }

    /// `frame`, moved down and to the right until no window is exactly there.
    static func cascaded(_ frame: CGRect, avoiding taken: [CGRect]) -> CGRect {
        var frame = frame
        while taken.contains(frame) { frame = frame.offsetBy(dx: 22, dy: -22) }
        return frame
    }
}

/// One value per document (UserDefaults, keyed by DocumentKey, LRU cap 256).
@MainActor
final class DocumentMemory<Value> {

    private let defaults: UserDefaults
    private let key: String
    private let field: String
    private let cap = 256
    private var store: [(path: String, value: Value)]

    init(key: String, field: String, defaults: UserDefaults = .standard) {
        self.key = key
        self.field = field
        self.defaults = defaults
        let raw = defaults.array(forKey: key) as? [[String: Any]] ?? []
        store = raw.compactMap { d in
            guard let path = d["path"] as? String, let value = d[field] as? Value else { return nil }
            return (path, value)
        }
    }

    subscript(document: DocumentKey) -> Value? {
        get { store.first { $0.path == document.canonicalPath }?.value }
        set {
            store.removeAll { $0.path == document.canonicalPath }
            if let newValue { store.insert((document.canonicalPath, newValue), at: 0) }
            store = Array(store.prefix(cap))
            defaults.set(store.map { ["path": $0.path, field: $0.value] }, forKey: key)
        }
    }
}
