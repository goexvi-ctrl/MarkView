import Testing
import Foundation
@testable import MarkViewCore

@Suite("LinkClassifier")
struct LinkClassifierTests {

    private let docURL = URL(fileURLWithPath: "/tmp/docs/readme.md")

    @Test("Fragment-only link -> anchor")
    func fragmentOnly() {
        let url = URL(string: "#setup")!
        if case .anchor(let slug) = LinkClassifier.classify(url: url, documentURL: docURL, received: false) {
            #expect(slug == "setup")
        } else {
            Issue.record("Expected .anchor")
        }
    }

    @Test("http URL -> openExternal")
    func httpExternal() {
        let url = URL(string: "https://example.com")!
        if case .openExternal = LinkClassifier.classify(url: url, documentURL: docURL, received: false) {
            // pass
        } else {
            Issue.record("Expected .openExternal")
        }
    }

    @Test("mailto -> openExternal")
    func mailto() {
        let url = URL(string: "mailto:user@example.com")!
        if case .openExternal = LinkClassifier.classify(url: url, documentURL: docURL, received: false) {
            // pass
        } else {
            Issue.record("Expected .openExternal")
        }
    }

    @Test("Missing local file -> notFound")
    func missingFile() {
        let url = URL(fileURLWithPath: "/nonexistent/path/file.md")
        if case .notFound = LinkClassifier.classify(url: url, documentURL: docURL, received: false) {
            // pass
        } else {
            Issue.record("Expected .notFound")
        }
    }

    @Test("Same-document fragment URL -> anchor (regression: #viewer-integration)")
    func sameDocumentFragment() {
        // href="#viewer-integration" resolved against file:///tmp/docs/readme.md
        // produces file:///tmp/docs/readme.md#viewer-integration
        let fragmentURL = URL(string: "#viewer-integration", relativeTo: docURL)!
        if case .anchor(let slug) = LinkClassifier.classify(url: fragmentURL, documentURL: docURL, received: false) {
            #expect(slug == "viewer-integration")
        } else {
            Issue.record("Expected .anchor for same-document fragment URL")
        }
    }

    @Test("Fragment resolved against directory does not open Finder")
    func fragmentAgainstDirectory() {
        let dirURL = docURL.deletingLastPathComponent()
        let fragmentURL = URL(string: "#some-heading", relativeTo: dirURL)!
        // Should return .anchor, not .openWithDefaultApp (the directory)
        if case .openWithDefaultApp = LinkClassifier.classify(url: fragmentURL, documentURL: docURL, received: false) {
            Issue.record("Fragment-against-directory must not open Finder")
        }
    }

    // MARK: - What must not be opened

    private func isRefused(_ action: LinkAction) -> Bool {
        if case .refused = action { return true } else { return false }
    }

    @Test("Only files are local, whatever exists at the path", arguments: [
        "smb://host/etc/hosts", "ftp:/etc/hosts", "javascript:/etc/hosts",
        "file://host/etc/hosts", "//host/etc/hosts",
    ])
    func otherSchemesAndHosts(href: String) throws {
        let url = try #require(URL(string: href, relativeTo: docURL)?.standardized)
        #expect(isRefused(LinkClassifier.classify(url: url, documentURL: docURL, received: false)))
    }

    @Test("file: links to this computer still work", arguments: [
        "/etc/hosts", "file:///etc/hosts", "file://localhost/etc/hosts",
    ])
    func localFiles(href: String) throws {
        let url = try #require(URL(string: href, relativeTo: docURL)?.standardized)
        guard case .openWithDefaultApp = LinkClassifier.classify(url: url, documentURL: docURL, received: false)
        else { Issue.record("Expected .openWithDefaultApp for \(href)"); return }
    }

    @Test("Relative links are relative to the document's folder; programs are not opened")
    func relativeLinks() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("mv-links-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder.appendingPathComponent("sub/Fake.app"), withIntermediateDirectories: true)
        let shown = ["a.pdf", "a.png", "a.txt", "a.html", "a.swift", "a.go", "a.csv", "LICENSE", "TODO", "sub/a.json"]
        let run = ["a.command", "a.sh", "a.pl", "a.tool", "a.jar", "a.fileloc", "a.pkg", "a.saver", "program"]
        for p in ["doc.md", "b c.md", "sub/b.md"] + shown + run {
            try Data("x\n".utf8).write(to: folder.appendingPathComponent(p))
        }
        try fm.setAttributes([.posixPermissions: 0o755],
                             ofItemAtPath: folder.appendingPathComponent("program").path)
        try fm.createSymbolicLink(atPath: folder.appendingPathComponent("manual.pdf").path,
                                  withDestinationPath: "a.command")
        let doc = folder.appendingPathComponent("doc.md")
        // As the page's click handler has it, and as the navigation delegate does.
        func actions(_ href: String) throws -> [LinkAction] {
            let url = try #require(URL(string: href, relativeTo: doc))
            return [url.standardized, url.absoluteURL].map {
                LinkClassifier.classify(url: $0, documentURL: doc, received: false)
            }
        }
        for href in ["sub/b.md", "./sub/b.md", "sub/../sub/b.md", "b%20c.md", "sub/b.md#part"] {
            for action in try actions(href) {
                guard case .openMarkdown(let url) = action else { Issue.record("\(href)"); continue }
                #expect(fm.fileExists(atPath: url.path))
            }
        }
        for href in shown + ["sub/"] {
            for action in try actions(href) {
                guard case .openWithDefaultApp = action else { Issue.record("\(href): \(action)"); continue }
            }
        }
        for href in run + ["sub/Fake.app", "manual.pdf"] {
            for action in try actions(href) {
                guard case .showInFinder = action else { Issue.record("\(href): \(action)"); continue }
            }
        }
    }

    @Test("A received document opens only Markdown files that came with it")
    func received() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mv-links-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("doc")
        try fm.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        for p in ["doc/a.md", "doc/sub/b.md", "doc/a.png", "doc/run.command", "outside.md"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(p))
        }
        try fm.createSymbolicLink(atPath: folder.appendingPathComponent("link.md").path,
                                  withDestinationPath: "../outside.md")
        let doc = folder.appendingPathComponent("a.md")
        func action(_ href: String) throws -> LinkAction {
            let url = try #require(URL(string: href, relativeTo: doc)?.standardized)
            return LinkClassifier.classify(url: url, documentURL: doc, received: true)
        }

        for href in ["/etc/hosts", "/System/Applications/Calculator.app", "run.command", "a.png", "sub",
                     "../outside.md", "link.md", root.path + "/outside.md", "//host/a.md"] {
            #expect(isRefused(try action(href)), "\(href)")
        }
        guard case .openMarkdown = try action("sub/b.md") else { Issue.record("sub/b.md"); return }
        guard case .notFound = try action("missing.md") else { Issue.record("missing.md"); return }
        guard case .openExternal = try action("https://example.com/") else { Issue.record("https"); return }
        guard case .anchor = try action("#x") else { Issue.record("#x"); return }
    }
}
