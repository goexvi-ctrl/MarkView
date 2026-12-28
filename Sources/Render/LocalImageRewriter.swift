import Foundation

// Rewrites document-relative (and absolute-path / file://) <img src> values
// to the mvimg:// custom scheme so they are served off disk by
// LocalImageSchemeHandler. loadHTMLString(_:baseURL:) does not grant the
// WebContent process read access to the document's directory, so plain
// file:// images never load; routing them through the scheme handler does.
// Pure Foundation so both the macOS and iPad targets can share it.
enum LocalImageRewriter {

    /// Rewrites local `<img src>` values in a rendered body. Network
    /// (http/https), data:, and asset:// sources are left untouched.
    /// `baseDir` is the directory containing the document, `document` which one
    /// of a comparison it is; the images of each come from its own directory.
    static func rewriteLocalImageSources(in body: String, baseDir: URL, document: Document = .shown) -> String {
        // The body is post-sanitize, so img src values are always double-quoted.
        rewrite("(<img\\b[^>]*?\\ssrc=\")([^\"]*)(\")", in: body) {
            localImageSrc($0, baseDir: baseDir, document: document)
        }
    }

    /// The host in an mvimg:// URL.
    enum Document: String {
        case shown = "localhost"
        case compared = "compared"
    }

    /// Makes relative links absolute, for a body on a page that has another
    /// directory as its base. Links within the page stay as they are.
    static func rewriteRelativeLinks(in body: String, baseDir: URL) -> String {
        let base = URL(fileURLWithPath: baseDir.path, isDirectory: true)
        return rewrite("(<a\\b[^>]*?\\shref=\")([^\"#][^\"]*)(\")", in: body) { href in
            guard let url = URL(string: href, relativeTo: base), url.scheme == "file" else { return nil }
            return url.absoluteString
        }
    }

    /// Replaces the second group of every match with what `value` returns for
    /// it; nil leaves it alone.
    private static func rewrite(_ pattern: String, in body: String, value: (String) -> String?) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return body
        }

        let ns = body as NSString
        var output = ""
        var lastEnd = 0
        for m in re.matches(in: body, range: NSRange(location: 0, length: ns.length)) {
            output += ns.substring(with: NSRange(location: lastEnd, length: m.range.location - lastEnd))
            lastEnd = m.range.location + m.range.length

            let prefix = ns.substring(with: m.range(at: 1))
            let src    = ns.substring(with: m.range(at: 2))
            let suffix = ns.substring(with: m.range(at: 3))

            let newSrc = value(src) ?? src
            output += prefix + newSrc + suffix
        }
        output += ns.substring(from: lastEnd)
        return output
    }

    /// Maps a single `src` to an `mvimg://` URL when it refers to a local file,
    /// or returns nil to leave it unchanged.
    private static func localImageSrc(_ src: String, baseDir: URL, document: Document) -> String? {
        if src.hasPrefix("#") || src.isEmpty { return nil }

        // Detect an explicit URL scheme (e.g. http:, https:, data:, asset:, mvimg:).
        if let r = src.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*:", options: .regularExpression) {
            let scheme = src[src.startIndex..<src.index(before: r.upperBound)].lowercased()
            guard scheme == "file" else { return nil }  // leave non-file schemes alone
            guard let path = URL(string: src)?.path, !path.isEmpty else { return nil }
            return mvimgURL(forPath: path, document: document)
        }

        // No scheme: a relative or absolute local filesystem path.
        let decoded = src.removingPercentEncoding ?? src
        let fileURL = decoded.hasPrefix("/")
            ? URL(fileURLWithPath: decoded)
            : URL(fileURLWithPath: decoded, relativeTo: baseDir)
        return mvimgURL(forPath: fileURL.standardizedFileURL.path, document: document)
    }

    private static func mvimgURL(forPath path: String, document: Document) -> String? {
        var comps = URLComponents()
        comps.scheme = "mvimg"
        comps.host = document.rawValue
        comps.path = path  // absolute, begins with "/"; URLComponents percent-encodes
        return comps.url?.absoluteString
    }
}
