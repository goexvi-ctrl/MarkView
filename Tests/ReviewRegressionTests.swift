import Testing
import Foundation
import JavaScriptCore
@testable import MarkViewCore

// Regression tests for the 2026-12-26 code review (Tasks.md M11).

@Suite("GitClient runs no program chosen by the repository")
@MainActor
struct GitClientSafetyTests {

    /// A repository with two commits to doc.md, and a script that leaves a
    /// marker file if anything runs it.
    private struct Repo {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mv-git-\(UUID().uuidString)")
        var work: URL { root.appendingPathComponent("work") }
        var doc: URL { work.appendingPathComponent("doc.md") }
        var payload: URL { root.appendingPathComponent("payload") }
        var payloadRan: Bool {
            FileManager.default.fileExists(atPath: root.appendingPathComponent("RAN").path)
        }

        init() throws {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try "#!/bin/sh\ntouch '\(root.path)/RAN'\nexit 1\n"
                .write(to: payload, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: payload.path)
            try git("init", "-q")
            for text in ["one", "two"] {
                try text.write(to: doc, atomically: true, encoding: .utf8)
                try git("add", "doc.md")
                try git("commit", "-q", "-m", text)
            }
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        /// Plain git, without MarkView's protections or the user's config.
        @discardableResult
        func git(_ args: String..., input: String = "", mayFail: Bool = false) throws -> String {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = ["git", "-C", work.path, "-c", "user.name=t", "-c", "user.email=t@example.invalid"] + args
            p.environment = ProcessInfo.processInfo.environment
                .merging(["GIT_CONFIG_GLOBAL": "/dev/null"]) { $1 }
            let stdin = Pipe(), stdout = Pipe()
            p.standardInput = stdin
            p.standardOutput = stdout
            p.standardError = FileHandle.nullDevice
            try p.run()
            stdin.fileHandleForWriting.write(Data(input.utf8))
            try stdin.fileHandleForWriting.close()
            let out = stdout.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if !mayFail { try #require(p.terminationStatus == 0, "git \(args)") }
            return String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func resetMarker() { try? FileManager.default.removeItem(at: root.appendingPathComponent("RAN")) }
    }

    @Test("Ordinary history still works")
    func history() async throws {
        let repo = try Repo()
        defer { repo.remove() }
        let client = GitClient()
        let versions = try await client.history(for: repo.doc)
        #expect(versions.map(\.subject).dropFirst() == ["two", "one"])
        #expect(try await client.content(at: versions[2].sha, for: repo.doc) == "one")
        #expect(try await client.commitMessage(for: versions[1].sha, file: repo.doc) == "two")
    }

    @Test("Signature check of a signed commit")
    func signature() async throws {
        let repo = try Repo()
        defer { repo.remove() }
        // Any gpgsig header will do; it need not be a real signature.
        let commit = """
            tree \(try repo.git("rev-parse", "HEAD^{tree}"))
            parent \(try repo.git("rev-parse", "HEAD~1"))
            author t <t@example.invalid> 1700000000 +0000
            committer t <t@example.invalid> 1700000000 +0000
            gpgsig -----BEGIN PGP SIGNATURE-----
             x
             -----END PGP SIGNATURE-----

            signed

            """
        let sha = try repo.git("hash-object", "-t", "commit", "-w", "--stdin", input: commit)
        try repo.git("update-ref", "HEAD", sha)
        try repo.git("config", "log.showSignature", "true")
        try repo.git("config", "gpg.program", repo.payload.path)

        // The trap works on plain git, or the test would prove nothing.
        try repo.git("log", "--oneline", mayFail: true)
        try #require(repo.payloadRan)
        repo.resetMarker()

        let client = GitClient()
        let versions = try await client.history(for: repo.doc)
        #expect(versions.contains { $0.subject == "signed" })
        _ = try await client.commitMessage(for: sha, file: repo.doc)
        _ = try await client.content(at: sha, for: repo.doc)
        #expect(!repo.payloadRan)
    }

    @Test("Fetch of an object missing from a partial clone")
    func lazyFetch() async throws {
        let repo = try Repo()
        defer { repo.remove() }
        let tree = try repo.git("rev-parse", "HEAD~1^{tree}")
        for (key, value) in [("core.repositoryformatversion", "1"),
                             ("extensions.partialClone", "origin"),
                             ("remote.origin.url", "ssh://host.invalid/x"),
                             ("remote.origin.promisor", "true"),
                             ("core.sshCommand", repo.payload.path)] {
            try repo.git("config", key, value)
        }
        try FileManager.default.removeItem(
            at: repo.work.appendingPathComponent(".git/objects/\(tree.prefix(2))/\(tree.dropFirst(2))"))

        try repo.git("log", "--oneline", "--", "doc.md", mayFail: true)
        try #require(repo.payloadRan)
        repo.resetMarker()

        _ = try? await GitClient().history(for: repo.doc)
        #expect(!repo.payloadRan)
    }
}

@Suite("Swift to page bridge")
struct PageBridgeTests {

    @Test("Document text cannot leave a string literal", arguments: [
        "plain", "it's", "x\\');injected=1;//", "x\\\\');injected=1;//", "x\");injected=1;//",
        "a\nb\r\u{2028}\u{2029}c", "</script>", "\u{0}\u{7}", "h\u{E9}\u{1F600}", "",
    ])
    func literal(slug: String) throws {
        let js = try #require(JSContext())
        js.evaluateScript("var got = null, injected = 0; function scrollToAnchor(s) { got = s }")
        js.evaluateScript("scrollToAnchor(\(PageBridge.jsString(slug)))")
        #expect(js.exception == nil)
        #expect(js.objectForKeyedSubscript("got").toString() == slug)
        #expect(js.objectForKeyedSubscript("injected").toInt32() == 0)
    }

    @Test("The nonce changes only with the page; every render is numbered")
    func pageLoad() {
        var page = PageLoad()
        page.begin(updatingInPlace: false)
        let nonce = page.nonce, generation = page.generation
        page.begin(updatingInPlace: true)
        #expect(page.nonce == nonce)
        #expect(page.generation != generation)
        page.begin(updatingInPlace: false)
        #expect(page.nonce != nonce)
    }
}

@Suite("Delete on close")
struct CloseCleanupTests {

    @Test("Never deletes a file the user opened, in either order")
    func userFile() {
        var userFirst = CloseCleanup(requested: false, openedByUser: true)
        userFirst.reopened(requested: true, byUser: false)
        #expect(!userFirst.deletesFile)

        var senderFirst = CloseCleanup(requested: true, openedByUser: false)
        senderFirst.reopened(requested: false, byUser: true)
        #expect(!senderFirst.deletesFile)
        senderFirst.reopened(requested: true, byUser: false)
        #expect(!senderFirst.deletesFile)
    }

    @Test("A sender's request sticks")
    func senderFile() {
        #expect(CloseCleanup(requested: true, openedByUser: false).deletesFile)
        var tab = CloseCleanup(requested: false, openedByUser: false)
        #expect(!tab.deletesFile)
        tab.reopened(requested: true, byUser: false)
        tab.reopened(requested: false, byUser: false)
        #expect(tab.deletesFile)
    }
}

@Suite("HTMLSanitizer review fixes")
struct SanitizerReviewTests {

    // The old sanitizer needed minutes for the first five.
    @Test("Time stays in proportion to size", arguments: [
        "<a ", "<base>", "<script>", "<!--", "</", "<a x=\"", "<b>x</b>", "<a href='&#1;", "<img alt=' on=",
    ])
    func linear(unit: String) {
        let input = String(repeating: unit, count: 200_000 / unit.utf8.count)
        let took = ContinuousClock().measure { _ = HTMLSanitizer.sanitize(input) }
        #expect(took < .seconds(5), "\(took)")
    }

    @Test("Values keep their quotes, so nothing after them becomes an attribute")
    func attributeBoundaries() {
        let out = HTMLSanitizer.sanitize(
            "<img alt=\"<img src=x onfoo=1//\"> x=\" src=x onerror=alert(1) style=position:fixed>")
        #expect(out == "<img alt=\"&lt;img src=x onfoo=1//\"> x=\" src=x onerror=alert(1) style=position:fixed>")
        // A quote followed by a combining mark is still a quote.
        #expect(HTMLSanitizer.sanitize("<img title='a\"\u{301} style=x'>")
                == "<img title=\"a&quot;\u{301} style=x\">")
    }

    @Test("Tags are read as before", arguments: [
        ("<br/>", "<br />"),
        ("<P>x</P>", "<p>x</p>"),
        ("a < b", "a &lt; b"),
        ("</>", "&lt;/>"),
        ("<svg><p>x</p></svg>", "<p>x</p>"),
        ("a<SCRIPT x>1</Script>b", "ab"),
        ("<script>1", "1"),
        ("<!-- a --><!-- b -->c", "c"),
        ("<img alt=\"\" src=\"a.png\"/>", "<img alt src=\"a.png\" />"),
        ("h\u{E9}<b>\u{1F600}</b>", "h\u{E9}<b>\u{1F600}</b>"),
    ])
    func tags(input: String, expected: String) {
        #expect(HTMLSanitizer.sanitize(input) == expected)
    }

    @Test("Only cmark's own class and id values are kept", arguments: [
        ("<code class=\"language-c++ evil\">", "<code class=\"language-c++\">"),
        ("<code class=\"evil\">", "<code>"),
        ("<li id=\"content\">", "<li>"),
        ("<a id=\"fnref-1\" class=\"code-toolbar\">", "<a id=\"fnref-1\">"),
        ("<sup class=\"footnote-ref\">", "<sup class=\"footnote-ref\">"),
    ])
    func tokens(input: String, expected: String) {
        #expect(HTMLSanitizer.sanitize(input) == expected)
    }
}

@Suite("Anchors defined in the document")
struct AnchorTests {

    @Test("Their ids are kept, but cannot be the page's own", arguments: [
        ("<a id=\"D241\"></a>", "<a id=\"user-content-D241\"></a>"),
        ("<a name='top'>", "<a name=\"user-content-top\">"),
        ("<a id=\"content\">", "<a id=\"user-content-content\">"),
        ("<a id=\"\">", "<a>"),
        ("<a id='\" onclick=x'>", "<a id=\"user-content-&quot; onclick=x\">"),
    ])
    func ids(input: String, expected: String) {
        #expect(HTMLSanitizer.sanitize(input) == expected)
    }

    @Test("The page finds them, and opens the sections they are in", arguments: [
        ("D241", "user-content-D241"), ("top", "name:user-content-top"),
        ("content", "user-content-content"), ("a-heading", "a-heading"),
        ("%C3%A9", "user-content-\u{E9}"), ("100%", "none"), ("missing", "none"),
    ])
    func lookup(slug: String, expected: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/WebAssets")
        let shared = try String(contentsOf: root.appendingPathComponent("shared.js"), encoding: .utf8)
        let app = try String(contentsOf: root.appendingPathComponent("app.js"), encoding: .utf8)
        let start = try #require(app.range(of: "function findAnchor(")).lowerBound
        let end = try #require(app.range(of: "// ---- Settings update ----")).lowerBound
        let js = try #require(JSContext())
        js.evaluateScript("""
            var got = 'none';
            var outer = { parentElement: { closest: function() { return null; } } };
            var inner = { parentElement: { closest: function() { return outer; } } };
            function element(id) {
              return { scrollIntoView: function() { got = inner.open && outer.open ? id : 'closed'; },
                       closest: function() { return inner; } };
            }
            var ids = ['user-content-D241', 'content', 'user-content-content', 'a-heading', 'user-content-\u{E9}'];
            var document = {
              getElementById: function(id) { return ids.indexOf(id) < 0 ? null : element(id); },
              getElementsByName: function(n) { return n === 'user-content-top' ? [element('name:' + n)] : []; }
            };
            """)
        js.evaluateScript(shared)
        js.evaluateScript(String(app[start..<end]))
        js.evaluateScript("scrollToAnchor(\(PageBridge.jsString(slug)))")
        #expect(js.exception == nil)
        #expect(js.objectForKeyedSubscript("got").toString() == expected)
    }
}

@Suite("Renderer review fixes")
struct RendererReviewTests {

    @Test("Footnote links lead somewhere, both ways")
    func footnotes() throws {
        let out = MarkdownRenderer.renderMarkdown("Text[^1] and[^n\u{E9}]\n\n[^1]: Note\n\n[^n\u{E9}]: More")
        let links = out.matches(of: /href="#([^"]+)"/).map { String($0.1) }
        #expect(links.count == 4)
        for id in links { #expect(out.contains("id=\"\(id)\""), "\(id)\n\(out)") }
    }

    @Test("Renders that overlap do not disturb each other")
    func concurrent() async {
        let input = String(repeating: "~~gone~~ and www.example.com\n\n", count: 50)
        let expected = MarkdownRenderer.renderMarkdown(input)
        #expect(expected.components(separatedBy: "<del>gone</del>").count == 51)
        let same = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<200 { group.addTask { MarkdownRenderer.renderMarkdown(input) == expected } }
            return await group.reduce(true) { $0 && $1 }
        }
        #expect(same)
    }

    @Test("Hostile Markdown renders in reasonable time", arguments: [
        "<a ", "<base>", "$a ", "$$", "`a", "[", "*a ", "<!--", "![](a.png) ",
    ])
    func hostile(unit: String) {
        let input = String(repeating: unit, count: 48_000 / unit.utf8.count)
        let took = ContinuousClock().measure {
            let body = MarkdownRenderer.renderMarkdown(input)
            _ = LocalImageRewriter.rewriteLocalImageSources(in: body, baseDir: URL(fileURLWithPath: "/tmp"))
        }
        #expect(took < .seconds(5), "\(took)")
    }
}

// NVI_OPERATIONS_DIVERGENCES.md, 2026-12-27: a stray backtick in one list item
// put the scanner out of step, and a "$$" in a code span 1900 lines later
// opened a math block that ran to the end of the file.
@Suite("Code and math regions stay inside their block")
struct RegionScanTests {

    @Test("No math is found in", arguments: [
        "- the d` and d`` commands\n- `$$` and `:$$d`\n\n<a id=\"x\"></a>\n\n- `a<b>` `$$d`\n",
        "# a ` b\n`$$` c `$$`\n",
        "| a ` b |\n| `$$` | `$$` |\n",
        "a \\` b `$$` c `$$`\n",
        "a ``` b `` `$$` `` c `$$`\n",
        "- x\n\n  ```sh\n  echo ` $$\n  ```\n\n  echo `$$`\n",
        "- ```sh\n  echo $$\n  echo $$\n  ```\n",
        "```sh\r\necho $$\r\n```\r\n\r\n`$$`\r\n",
        "costs $$ here\n\nand $$ there\n",
        "pid $$ from `echo $$`\n",
    ])
    func noMath(_ source: String) {
        let out = MarkdownRenderer.renderMarkdown(source)
        #expect(!out.contains("math-display"))
        #expect(!out.contains("&amp;lt;"))
    }

    @Test("Backslashes in code are kept when a dollar sign comes before")
    func dollarBeforeCode() {
        #expect(MarkdownRenderer.renderMarkdown("costs $5, `a\\b$`").contains("<code>a\\b$</code>"))
    }

    @Test("Math is still found")
    func math() {
        let block = "$$\n\\begin{matrix}\na & b \\\\\n- c & d\n=\n\\end{matrix}\n$$"
        #expect(MarkdownRenderer.renderMarkdown("Text:\n\(block)\nmore").contains(
            "<div class=\"math-display\">" + block.replacingOccurrences(of: "&", with: "&amp;") + "</div>"))
        #expect(MarkdownRenderer.renderMarkdown("so $a \\\\ b$ é").contains("$a \\\\ b$</span> é"))
    }

    @Test("Scanning takes linear time", arguments: ["$a ", "$$ `a` ", "\\( ", "` `` ``` ", "- `\n", "> "])
    func linear(_ unit: String) {
        let source = String(repeating: unit, count: 200_000 / unit.utf8.count)
        let took = ContinuousClock().measure { _ = MarkdownRenderer.renderMarkdown(source) }
        #expect(took < .seconds(5))
    }
}
