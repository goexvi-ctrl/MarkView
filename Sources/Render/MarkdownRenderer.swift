import Foundation
import CmarkGFM

// Converts a MarkdownDocument to an HTML body string using cmark-gfm.
// Plain text files bypass the Markdown pipeline entirely (D-5.7).
enum MarkdownRenderer {

    static func render(document: MarkdownDocument, allowUnsafeHTML: Bool = false) -> String {
        render(text: document.text, fileType: document.fileType, allowUnsafeHTML: allowUnsafeHTML)
    }

    /// Render arbitrary source text using the same pipeline as a live document
    /// of the given type. Used for git historical snapshots (no live file required).
    /// With `math` false dollar signs mean nothing.
    static func render(text: String, fileType: MarkdownDocument.FileType,
                       allowUnsafeHTML: Bool = false, math: Bool = true) -> String {
        switch fileType {
        case .plainText:
            return renderPlainText(text)
        case .markdown:
            return renderMarkdown(text, allowUnsafeHTML: allowUnsafeHTML, math: math)
        }
    }

    // MARK: - Markdown (cmark-gfm, D-5.1)

    static func renderMarkdown(_ text: String, allowUnsafeHTML: Bool = false, math: Bool = true) -> String {
        // 1. Take the formulas out of cmark's way.
        //    (Mermaid fenced blocks pass through as normal code blocks for
        //    client-side rendering with the real mermaid.js library.)
        var formulas = InlineFormulas()
        let source = math ? extractMath(text, into: &formulas) : text

        // 2. Parse and render.
        guard var html = cmarkHTML(source) else { return "" }

        // 3. Sanitise. Formulas inside a tag (a link's title, say) go back
        //    first, so that the sanitizer sees the attribute as it will be.
        html = formulas.restore(in: html, onlyInTags: true)
        if !allowUnsafeHTML { html = HTMLSanitizer.sanitize(html) }
        html = formulas.restore(in: html)

        // Robustness: if cmark produced nothing (e.g. unexpected parse issue with
        // certain fenced blocks or edge cases), fall back to showing the raw text.
        // This prevents completely blank windows.
        if html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            html = "<pre class=\"plain-text\">\(htmlEscape(text))</pre>"
        }

        return html
    }

    /// cmark-gfm is not thread-safe: registering its extensions, and the table
    /// of characters they treat as special, are global. Overlapping renders (a
    /// comparison renders both sides at once) lose strikethrough at random, or
    /// abort if they are the first. The rest of the pipeline runs in parallel.
    private static let cmarkLock = NSLock()

    private static func cmarkHTML(_ markdown: String) -> String? {
        cmarkLock.lock()
        defer { cmarkLock.unlock() }

        cmark_gfm_core_extensions_ensure_registered()

        // Always enable CMARK_OPT_UNSAFE so raw HTML (including the math <div>
        // blocks inserted above) is passed through rather than replaced with a
        // comment.  Safety is provided by HTMLSanitizer when allowUnsafeHTML = false.
        let options: Int32 = CMARK_OPT_FOOTNOTES | CMARK_OPT_UNSAFE

        guard let parser = cmark_parser_new(options) else { return nil }
        defer { cmark_parser_free(parser) }

        let extNames = ["table", "strikethrough", "autolink", "tagfilter", "tasklist"]
        for name in extNames {
            if let ext = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, ext)
            }
        }

        let bytes = Array(markdown.utf8)
        cmark_parser_feed(parser, bytes, bytes.count)
        guard let doc = cmark_parser_finish(parser) else { return nil }
        defer { cmark_node_free(doc) }

        var extList: UnsafeMutablePointer<cmark_llist>? = nil
        let mem = cmark_get_default_mem_allocator()
        for name in extNames {
            if let ext = cmark_find_syntax_extension(name) {
                extList = cmark_llist_append(mem, extList, UnsafeMutableRawPointer(ext))
            }
        }
        defer { if extList != nil { cmark_llist_free(mem, extList) } }

        guard let raw = cmark_render_html(doc, options, extList) else { return nil }
        defer { free(raw) }
        return String(cString: raw)
    }

    // MARK: - Plain text (D-5.7)

    static func renderPlainText(_ text: String) -> String {
        "<pre class=\"plain-text\">\(htmlEscape(text))</pre>"
    }

    // MARK: - Math

    // MarkdownScanner decides what is a formula. The page typesets the elements
    // marked here and looks for no dollar signs itself (runKaTeX in math.js), so
    // that "\$" and prices stay text.
    //
    // $$...$$ becomes a CommonMark type-6 HTML block (<div>), which cmark passes
    // through verbatim. As Markdown, "\\" (a LaTeX row break) would lose a
    // backslash, and a line with only "=" or "-" would make the lines before it
    // a heading. & < > are encoded; the browser decodes them again.
    //
    // $...$ becomes a word cmark has no use for, and a <span> afterwards.
    //
    // Fenced code blocks and inline code spans are skipped entirely.
    private static func extractMath(_ source: String, into formulas: inout InlineFormulas) -> String {
        var scanner = MarkdownScanner(source)
        let bytes = scanner.bytes
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + bytes.count / 8)
        var i = 0

        func copy(to end: Int) {
            out += bytes[i..<end]
            i = end
        }

        while i < bytes.count {
            switch bytes[i] {
            case UInt8(ascii: "\\") where scanner.isEscape(at: i):
                copy(to: i + 2)

            case UInt8(ascii: "`"), UInt8(ascii: "~"):
                if let end = scanner.fencedBlockEnd(at: i) {
                    copy(to: end)
                } else if bytes[i] == UInt8(ascii: "`") {
                    // Backticks that open no code span are text, all of them.
                    copy(to: scanner.codeSpanEnd(at: i) ?? scanner.backtickRunEnd(at: i))
                } else {
                    copy(to: i + 1)
                }

            case UInt8(ascii: "$"):
                if let end = scanner.displayMathEnd(at: i) {
                    let encoded = String(decoding: bytes[i..<end], as: UTF8.self)
                        .replacingOccurrences(of: "&", with: "&amp;")
                        .replacingOccurrences(of: "<", with: "&lt;")
                        .replacingOccurrences(of: ">", with: "&gt;")
                    // Two trailing newlines separate the HTML block from what follows
                    out += Array("\n<div class=\"math-display\">\(encoded)</div>\n\n".utf8)
                    i = end
                } else if let end = scanner.inlineMathEnd(at: i) {
                    out += formulas.placeholder(for: scanner.inlineMathText(from: i, to: end)).utf8
                    i = end
                } else {
                    copy(to: i + 1)
                }

            default:
                copy(to: i + 1)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// The $...$ formulas of one render, while words stand in for them.
    private struct InlineFormulas {
        /// Starts every placeholder. Random, so a document cannot contain it.
        private let prefix = Array("mvmath\(UUID().uuidString.lowercased().filter { $0 != "-" })x".utf8)
        private static let end = UInt8(ascii: "z")
        /// Formulas as HTML text, delimiters included.
        private var html: [[UInt8]] = []
        private var numbers: [String: Int] = [:]

        /// Letters and digits only, so cmark leaves it alone in text and URLs.
        /// Equal formulas share one: link labels that contain them must match.
        mutating func placeholder(for formula: String) -> String {
            let number = numbers[formula] ?? html.count
            if number == html.count {
                numbers[formula] = number
                html.append(Array(Self.encode(formula).utf8))
            }
            return String(decoding: prefix, as: UTF8.self) + "\(number)" + "z"
        }

        /// For text and quoted attributes alike. References such as "&lt;" stay
        /// references, as elsewhere in Markdown.
        private static func encode(_ formula: String) -> String {
            formula
                .replacing(/&(?!#[0-9]+;|#[xX][0-9a-fA-F]+;|[A-Za-z][A-Za-z0-9]*;)/, with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&#39;")
        }

        /// Replaces the placeholders in `page`: in text with a marked element,
        /// inside a tag with the formula alone.
        func restore(in page: String, onlyInTags: Bool = false) -> String {
            if html.isEmpty { return page }
            let bytes = Array(page.utf8)
            var out: [UInt8] = []
            out.reserveCapacity(bytes.count + bytes.count / 4)
            var inTag = false
            var i = 0
            while i < bytes.count {
                if bytes[i] == prefix[0], !(onlyInTags && !inTag),
                   let (number, next) = placeholder(in: bytes, at: i) {
                    if !inTag { out += Array("<span class=\"math-inline\">".utf8) }
                    out += html[number]
                    if !inTag { out += Array("</span>".utf8) }
                    i = next
                    continue
                }
                if bytes[i] == UInt8(ascii: "<") { inTag = true }
                if bytes[i] == UInt8(ascii: ">") { inTag = false }
                out.append(bytes[i])
                i += 1
            }
            return String(decoding: out, as: UTF8.self)
        }

        private func placeholder(in bytes: [UInt8], at i: Int) -> (number: Int, next: Int)? {
            guard bytes[i...].starts(with: prefix) else { return nil }
            var j = i + prefix.count, number = 0
            while j < bytes.count, (0x30...0x39).contains(bytes[j]), number < html.count {
                number = number * 10 + Int(bytes[j] - 0x30)
                j += 1
            }
            guard j < bytes.count, bytes[j] == Self.end, number < html.count else { return nil }
            return (number, j + 1)
        }
    }

    // MARK: - Helpers

    static func htmlEscape(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&",  with: "&amp;")
            .replacingOccurrences(of: "<",  with: "&lt;")
            .replacingOccurrences(of: ">",  with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
