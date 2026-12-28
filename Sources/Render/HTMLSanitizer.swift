import Foundation

// GitHub-style HTML sanitizer (D-11).
// Strips unsafe tags/attributes while keeping safe presentational elements
// including <ins>/<u> for underline. Mirrors GitHub's current allowed set.
enum HTMLSanitizer {

    // MARK: - Allowed elements

    private static let allowedTags: Set<String> = [
        "p", "br", "hr", "div", "span", "article", "section",
        "h1", "h2", "h3", "h4", "h5", "h6",
        "ul", "ol", "li", "dl", "dt", "dd",
        "em", "i", "strong", "b", "del", "s", "strike",
        "ins", "u",
        "kbd", "sub", "sup", "mark",
        "code", "pre", "tt",
        "a", "img",
        "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption",
        "blockquote", "details", "summary",
        "abbr",
    ]

    private static let allowedAttributes: [String: Set<String>] = [
        "a":       ["href", "title", "rel", "class", "id", "name"],
        "img":     ["src", "alt", "title", "width", "height"],
        "th":      ["align"],
        "td":      ["align"],
        "ol":      ["start", "reversed"],
        "li":      ["value", "id"],
        "abbr":    ["title"],
        "details": ["open"],
        // class allowed on block/inline containers (e.g. math-display, mermaid)
        "div":     ["class", "id"],
        "span":    ["class", "id"],
        // Only the values cmark itself writes; see allowedToken.
        "code":    ["class"],
        "section": ["class"],
        "sup":     ["class"],
    ]

    /// class and id values for the tags where not all are wanted. Mostly only
    /// cmark's own: the language of a fenced code block, and the two ends of a
    /// footnote.
    /// nil means the pair is not restricted.
    private static func allowedToken(tag: String, key: String) -> ((Substring) -> Bool)? {
        switch (tag, key) {
        case ("code", "class"):    return { $0.hasPrefix("language-") }
        case ("section", "class"): return { $0 == "footnotes" }
        case ("sup", "class"):     return { $0 == "footnote-ref" }
        case ("a", "class"):       return { $0 == "footnote-backref" }
        // Those of the comparison view: a document must not mark differences.
        case ("div", "class"), ("span", "class"): return { !$0.hasPrefix("diff-") }
        case ("li", "id"):         return { $0.hasPrefix("fn-") }
        default:                   return nil
        }
    }

    /// Goes before the id or name of an anchor the document defines itself
    /// (<a id="x">), as on GitHub, so that it cannot be taken for one of the
    /// page's own ids. scrollToAnchor in app.js looks for it.
    static let anchorPrefix = "user-content-"

    // MARK: - Sanitize

    // Every pass is a single scan over the UTF-8 bytes. A document can be
    // hostile, and patterns such as "<a[^>]*>" look ahead to the end of the
    // text from every "<" when there is no ">": 48 KB of "<a " took 14 s.
    static func sanitize(_ html: String) -> String {
        var bytes = Array(html.utf8)

        // Strip dangerous block tags and their content
        for tag in ["script", "style", "iframe", "object", "embed",
                    "frame", "frameset", "applet", "link", "meta", "base"] {
            bytes = removeTagWithContent(bytes, tag: tag)
        }

        bytes = removeComments(bytes)

        // Rebuild the remaining tags from the allowed names and attributes
        return filterTags(bytes)
    }

    // MARK: - Private helpers

    private static let lt = UInt8(ascii: "<"), gt = UInt8(ascii: ">"), slash = UInt8(ascii: "/")

    private static func isLetter(_ b: UInt8) -> Bool {
        (0x61...0x7A).contains(b | 0x20)
    }

    private static func isDigit(_ b: UInt8) -> Bool {
        (0x30...0x39).contains(b)
    }

    /// Index of `needle` (lowercase ASCII) at or after `start`, ignoring case.
    private static func find(_ needle: [UInt8], in bytes: [UInt8], from start: Int) -> Int? {
        guard bytes.count >= needle.count else { return nil }
        var i = start
        let last = bytes.count - needle.count
        while i <= last {
            var k = 0
            while k < needle.count {
                let b = bytes[i + k]
                guard ((0x41...0x5A).contains(b) ? b | 0x20 : b) == needle[k] else { break }
                k += 1
            }
            if k == needle.count { return i }
            i += 1
        }
        return nil
    }

    /// Removes each <tag ...> through the next </tag>. If one of the searches
    /// fails it would fail from any later position too, so the scan is over.
    private static func removeTagWithContent(_ bytes: [UInt8], tag: String) -> [UInt8] {
        let open = Array("<\(tag)".utf8), close = Array("</\(tag)>".utf8)
        var out: [UInt8] = []
        var pos = 0
        while let start = find(open, in: bytes, from: pos),
              let end = find([gt], in: bytes, from: start + open.count),
              let closing = find(close, in: bytes, from: end + 1) {
            out += bytes[pos..<start]
            pos = closing + close.count
        }
        return pos == 0 ? bytes : out + bytes[pos...]
    }

    /// Removes complete HTML comments before tag filtering; a comment may
    /// contain tag-like text that would otherwise split it into pieces. An
    /// unterminated "<!--" is left for filterTags to make text.
    private static func removeComments(_ bytes: [UInt8]) -> [UInt8] {
        let open = Array("<!--".utf8), close = Array("-->".utf8)
        var out: [UInt8] = []
        var pos = 0
        while let start = find(open, in: bytes, from: pos),
              let end = find(close, in: bytes, from: start + open.count) {
            out += bytes[pos..<start]
            pos = end + close.count
        }
        return pos == 0 ? bytes : out + bytes[pos...]
    }

    /// Drops tags that are not allowed and rebuilds the others. cmark escapes
    /// "<" in ordinary text as "&lt;", so a "<" that does not begin a complete
    /// tag is raw HTML: most dangerously a tag with no closing ">" at the end
    /// of the input, e.g.
    ///     <div>
    ///     <svg/onload="..."
    /// which the browser would still parse as a tag, attributes and all.
    /// Escaping every such "<" turns it into visible text.
    private static func filterTags(_ bytes: [UInt8]) -> String {
        let lastClose = bytes.lastIndex(of: gt) ?? -1
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var pos = 0

        while pos < bytes.count {
            guard bytes[pos] == lt else {
                out.append(bytes[pos])
                pos += 1
                continue
            }

            var nameStart = pos + 1
            let isClose = nameStart < bytes.count && bytes[nameStart] == slash
            if isClose { nameStart += 1 }
            guard nameStart < lastClose, isLetter(bytes[nameStart]) else {
                out += "&lt;".utf8
                pos += 1
                continue
            }

            var nameEnd = nameStart
            while isLetter(bytes[nameEnd]) || isDigit(bytes[nameEnd]) { nameEnd += 1 }
            var end = nameEnd
            while bytes[end] != gt { end += 1 }  // there is one: lastClose
            pos = end + 1

            let isSelf = end > nameEnd && bytes[end - 1] == slash
            let tagName = String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self).lowercased()
            let attrs = String(decoding: bytes[nameEnd..<(isSelf ? end - 1 : end)], as: UTF8.self)

            // Task list checkboxes: pass through with only type/disabled/checked
            if tagName == "input" {
                let lcAttrs = attrs.lowercased()
                if lcAttrs.contains("type=\"checkbox\"") || lcAttrs.contains("type='checkbox'") {
                    let disabled = lcAttrs.contains("disabled") ? " disabled" : ""
                    let checked  = lcAttrs.contains("checked")  ? " checked"  : ""
                    out += "<input type=\"checkbox\"\(disabled)\(checked)>".utf8
                }
                continue
            }

            guard allowedTags.contains(tagName) else { continue }

            if isClose {
                out += "</\(tagName)>".utf8
            } else {
                let clean = sanitizeAttributes(tagName: tagName, rawAttrs: attrs)
                out += (isSelf ? "<\(tagName)\(clean) />" : "<\(tagName)\(clean)>").utf8
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static let attributePattern = try! NSRegularExpression(
        pattern: "([a-zA-Z][a-zA-Z0-9_-]*)\\s*(?:=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=><`]+)))?")

    private static func sanitizeAttributes(tagName: String, rawAttrs: String) -> String {
        guard !rawAttrs.isEmpty, let allowed = allowedAttributes[tagName] else { return "" }

        var out = ""
        for m in attributePattern.matches(in: rawAttrs, range: NSRange(rawAttrs.startIndex..., in: rawAttrs)) {
            guard let keyRange = Range(m.range(at: 1), in: rawAttrs) else { continue }
            let key = rawAttrs[keyRange].lowercased()
            guard allowed.contains(key) else { continue }

            var value = (2...4).lazy
                .compactMap { Range(m.range(at: $0), in: rawAttrs) }
                .first.map { String(rawAttrs[$0]) } ?? ""

            if let wanted = allowedToken(tag: tagName, key: key) {
                value = value.split(whereSeparator: \.isWhitespace).filter(wanted).joined(separator: " ")
                if value.isEmpty { continue }
            }
            // cmark's own footnote ids stay as they are.
            if tagName == "a", key == "name" || (key == "id" && !value.hasPrefix("fnref-")) {
                if value.isEmpty { continue }
                value = anchorPrefix + value
            }
            if value.isEmpty {
                out += " \(key)"
                continue
            }
            if (key == "href" || key == "src") && !isAllowedURL(value) { continue }
            out += " \(key)=\"\(escapeAttribute(value))\""
        }
        return out
    }

    /// Works on scalars: String's own search would miss a quote that is
    /// followed by a combining mark.
    private static func escapeAttribute(_ value: String) -> String {
        var out = String.UnicodeScalarView()
        for u in value.unicodeScalars {
            switch u {
            case "\"": out.append(contentsOf: "&quot;".unicodeScalars)
            case "<":  out.append(contentsOf: "&lt;".unicodeScalars)
            default:   out.append(u)
            }
        }
        return String(out)
    }

    /// The value is checked as the browser will see it: the attribute value
    /// is emitted with its character references intact, and the browser
    /// decodes them, so "javascript&colon;..." or "java&#115;cript:..." would
    /// otherwise pass the scheme check. Named references other than the five
    /// cmark itself emits are refused outright; numeric ones are decoded.
    /// Tab/CR/LF are dropped and leading control characters and spaces
    /// trimmed, as the URL parser does.
    static func isAllowedURL(_ url: String) -> Bool {
        guard let decoded = decodeForURLCheck(url) else { return false }
        let lower = decoded.lowercased()
        if lower.hasPrefix("#") || lower.hasPrefix("/") || lower.hasPrefix("./") { return true }
        for scheme in ["http:", "https:", "mailto:", "tel:"] {
            if lower.hasPrefix(scheme) { return true }
        }
        return !lower.contains(":")
    }

    private static let safeNamedRefs: [String: String] = [
        "amp": "&", "quot": "\"", "lt": "<", "gt": ">", "apos": "'",
    ]

    private static func decodeForURLCheck(_ raw: String) -> String? {
        guard let re = try? NSRegularExpression(
            pattern: "&(?:#[xX]([0-9a-fA-F]+)|#([0-9]+)|([A-Za-z][A-Za-z0-9]*));?", options: []
        ) else { return nil }
        let ns = raw as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            last = m.range.location + m.range.length
            var scalar: UInt32?
            if m.range(at: 1).location != NSNotFound {
                scalar = UInt32(ns.substring(with: m.range(at: 1)), radix: 16)
            } else if m.range(at: 2).location != NSNotFound {
                scalar = UInt32(ns.substring(with: m.range(at: 2)), radix: 10)
            } else {
                let name = ns.substring(with: m.range(at: 3))
                guard let rep = safeNamedRefs[name] else { return nil }
                out += rep
                continue
            }
            guard let v = scalar, let u = Unicode.Scalar(v) else { return nil }
            out.unicodeScalars.append(u)
        }
        out += ns.substring(from: last)
        out.removeAll { $0 == "\t" || $0 == "\n" || $0 == "\r" || $0 == "\r\n" }
        return String(out.unicodeScalars.drop { $0.value <= 0x20 })
    }
}
