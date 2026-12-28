import CoreGraphics
import Foundation
import JavaScriptCore
import Testing
@testable import MarkViewCore

/// app.js or another web asset.
private func asset(_ name: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    return try String(contentsOf: root.appendingPathComponent("Resources/WebAssets/\(name)"), encoding: .utf8)
}

@Suite("Heading slugs")
struct SlugTests {

    static let headings = [
        "foo_bar", "Foo & Bar", "A / B", "Hello, World!", "Hello, World!", "Caf\u{E9} \u{4F60}\u{597D}",
        "a\u{203F}b", "x\u{301}", "\u{1F600} hi", "foo", "foo", "foo-1", "foo", "constructor", "a\nb", "Step 1.2: x\u{B2}",
    ]
    static let slugs = [
        "foo_bar", "foo--bar", "a--b", "hello-world", "hello-world-1", "caf\u{E9}-\u{4F60}\u{597D}",
        "a\u{203F}b", "x\u{301}", "-hi", "foo", "foo-1", "foo-1-1", "foo-2", "constructor", "a-b", "step-12-x\u{B2}",
    ]

    @Test("As on GitHub")
    func swift() {
        var slugger = HeadingSlugger()
        #expect(Self.headings.map { slugger.slug(for: $0) } == Self.slugs)
    }

    @Test("The page gives the same")
    func page() throws {
        let app = try asset("app.js")
        let start = try #require(app.range(of: "function makeSlugger(")).lowerBound
        let end = try #require(app.range(of: "function assignHeadingSlugs(")).lowerBound
        let js = try #require(JSContext())
        js.evaluateScript(String(app[start..<end]))
        js.setObject(Self.headings, forKeyedSubscript: "headings" as NSString)
        let got = js.evaluateScript("const slug = makeSlugger(); Array.from(headings).map(h => slug(h))")
        #expect(js.exception == nil)
        #expect(got?.toArray() as? [String] == Self.slugs)
    }
}

@MainActor
@Suite("Live reload")
struct FileWatcherTests {

    @MainActor final class Log {
        var texts: [String] = []
        var watcher: FileWatcher?
        let file: URL

        init(_ text: String) throws {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            file = dir.appendingPathComponent("doc.md")
            try write(text)
            watcher = FileWatcher(url: file) { [unowned self] in
                texts.append((try? String(contentsOf: file, encoding: .utf8)) ?? "gone")
            }
        }
        func write(_ text: String) throws { try text.write(to: file, atomically: false, encoding: .utf8) }
        func replace(_ text: String) throws { try text.write(to: file, atomically: true, encoding: .utf8) }
        func settle() async throws { try await Task.sleep(for: .milliseconds(400)) }
        /// Waits for `text` to be reported, and for the events of the change to
        /// end, so that none of them can stand in for those of the next one.
        func sees(_ text: String) async throws -> Bool {
            let deadline = ContinuousClock.now + .seconds(5)
            while texts.last != text, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            try await settle()
            return texts.last == text
        }
        func done() { watcher = nil; try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    }

    @Test("Edits in place are seen after an atomic save")
    func inPlaceAfterAtomic() async throws {
        let log = try Log("0")
        defer { log.done() }
        try log.write("1");   #expect(try await log.sees("1"))
        try log.replace("2"); #expect(try await log.sees("2"))
        try log.write("3");   #expect(try await log.sees("3"))
        try log.replace("4"); #expect(try await log.sees("4"))
        try log.write("5");   #expect(try await log.sees("5"))
    }

    @Test("A file that comes back is seen, and so are later edits")
    func removed() async throws {
        let log = try Log("0")
        defer { log.done() }
        try FileManager.default.removeItem(at: log.file); #expect(try await log.sees("gone"))
        try log.write("1"); #expect(try await log.sees("1"))
        try log.write("2"); #expect(try await log.sees("2"))
    }

    @Test("The old file is not followed when it was kept under another name")
    func hardLink() async throws {
        let log = try Log("0")
        defer { log.done() }
        let backup = log.file.appendingPathExtension("bak")
        try FileManager.default.linkItem(at: log.file, to: backup)
        try log.replace("1"); #expect(try await log.sees("1"))
        let before = log.texts.count
        try "x".write(to: backup, atomically: false, encoding: .utf8); try await log.settle()
        #expect(log.texts.count == before)
        try log.write("2"); #expect(try await log.sees("2"))
    }

    @Test("A file that is written all the time is shown about once a second")
    func continuous() async throws {
        let log = try Log("")
        defer { log.done() }
        for n in 0..<35 {
            try log.write("\(n)")
            try await Task.sleep(for: .milliseconds(100))
        }
        let during = log.texts.count
        #expect((2...6).contains(during), "\(during)")
        #expect(try await log.sees("34"))
    }
}

@MainActor
@Suite("Settings and what is remembered")
struct SettingsTests {

    @Test("The page can read the settings")
    func json() throws {
        let js = try #require(JSContext())
        js.evaluateScript("var got; function applySettings(s) { got = s; }")
        js.evaluateScript("applySettings(\(SettingsStore.shared.cssVariablesJSON()))")
        #expect(js.exception == nil)
        #expect(js.evaluateScript("got.codeFont").toString() == SettingsStore.shared.codeFontCSS)
        #expect(js.evaluateScript("got.baseFontSize").toString().hasSuffix("px"))
    }

    @Test("Documents received by ropend are recognized")
    func spool() {
        let spool = LocalImagePolicy.ropendSpoolDirectory
        #expect(LocalImagePolicy.isInRopendSpool(spool.appendingPathComponent("a")))
        #expect(LocalImagePolicy.isInRopendSpool(spool))
        #expect(!LocalImagePolicy.isInRopendSpool(URL(fileURLWithPath: "/tmp")))
    }

    @Test("A window goes back only where it can be reached")
    func frames() {
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 875), CGRect(x: 1440, y: 0, width: 1920, height: 1055)]
        func usable(_ x: Double, _ y: Double, _ w: Double = 900, _ h: Double = 700) -> Bool {
            WindowFrame.isUsable(CGRect(x: x, y: y, width: w, height: h), on: screens)
        }
        #expect(usable(100, 100))
        #expect(usable(2000, 200))
        #expect(usable(1000, 100))          // across both
        #expect(usable(-750, 100))
        #expect(!usable(-850, 100))
        #expect(!usable(100, 500))          // title bar above the screen
        #expect(!usable(-3000, 100))        // on a display that is gone
        #expect(!usable(100, 100, 200, 100))
        let frame = CGRect(x: 10, y: 100, width: 900, height: 700)
        #expect(WindowFrame.cascaded(frame, avoiding: []) == frame)
        #expect(WindowFrame.cascaded(frame, avoiding: [frame, frame.offsetBy(dx: 22, dy: -22)])
            == frame.offsetBy(dx: 44, dy: -44))
    }

    @Test("Per-document values survive, and the oldest go first")
    func memory() throws {
        let name = "MarkViewTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func key(_ n: Int) -> DocumentKey { DocumentKey(canonicalPath: "/doc\(n)") }

        // As versions before this one wrote it.
        defaults.set([["path": "/old", "zoom": 1.5]], forKey: "ZoomMemory")
        let zoom = DocumentMemory<Double>(key: "ZoomMemory", field: "zoom", defaults: defaults)
        #expect(zoom[DocumentKey(canonicalPath: "/old")] == 1.5)
        for n in 0..<256 { zoom[key(n)] = Double(n) }
        zoom[key(7)] = nil

        let again = DocumentMemory<Double>(key: "ZoomMemory", field: "zoom", defaults: defaults)
        #expect(again[DocumentKey(canonicalPath: "/old")] == nil)
        #expect(again[key(0)] == 0)
        #expect(again[key(7)] == nil)
        #expect(again[key(255)] == 255)
    }
}
