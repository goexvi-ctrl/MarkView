import Foundation
import UniformTypeIdentifiers

// Classifies a navigation URL into a LinkAction.
// Pure function with no side effects; fully unit-testable.
enum LinkAction {
    case anchor(String)             // #fragment -> scroll in current doc
    case openMarkdown(URL)          // local .md/.markdown -> open/raise window
    case openWithDefaultApp(URL)    // local non-markdown file -> NSWorkspace
    case showInFinder(URL)          // local file that opening might run
    case openExternal(URL)          // http/https/mailto/etc -> browser/mail
    case notFound(String)           // path could not be resolved to an existing file
    case refused(String)            // not opened, for safety; the text says why
}

enum LinkClassifier {

    /// `received`: the document came from another computer. Paths in it name
    /// files there, and a click must not open or launch what happens to be at
    /// the same place here. Only Markdown files that came with it are opened.
    static func classify(url: URL, documentURL: URL, received: Bool) -> LinkAction {
        // A relative link must keep the folder it is relative to: URLComponents
        // and url.path know nothing of a baseURL.
        let url = url.absoluteURL
        let raw = url.absoluteString

        // Fragment-only string (#heading) — shouldn't normally reach here
        // when the bridge handler checks href.hasPrefix("#") first, but kept as safety net.
        if raw.hasPrefix("#") {
            let fragment = String(raw.dropFirst())
            return fragment.isEmpty ? .notFound("Empty anchor") : .anchor(fragment)
        }

        let scheme = url.scheme?.lowercased() ?? ""

        // URL whose only interesting component is the fragment (scheme == about/empty, path empty)
        if let frag = url.fragment, scheme.isEmpty || scheme == "about",
           url.path.isEmpty || url.path == "/" {
            return frag.isEmpty ? .notFound("Empty anchor") : .anchor(frag)
        }

        // Same-document fragment: url path resolves to the current document (or its directory)
        // e.g. file:///path/README.md#section after resolving #section against the file URL.
        if let frag = url.fragment, !frag.isEmpty, url.isFileURL {
            let resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
            let docPath     = documentURL.resolvingSymlinksInPath().standardizedFileURL.path
            let dirPath     = documentURL.deletingLastPathComponent()
                                         .resolvingSymlinksInPath().standardizedFileURL.path
            if resolvedPath == docPath || resolvedPath == dirPath {
                return .anchor(frag)
            }
        }

        // External schemes -> open in browser / mail
        if ["http", "https", "mailto", "tel"].contains(scheme) {
            return .openExternal(url)
        }

        // Only files are left. By scheme, not by whether the path exists here:
        // smb://host/etc/hosts and file://host/etc/hosts do have such a path,
        // and "//host/etc/hosts" in a document becomes the second.
        guard scheme.isEmpty || scheme == "file" else {
            return .refused("Links of the type \(scheme): are not opened.")
        }
        if let host = url.host(percentEncoded: false), !host.isEmpty, host.lowercased() != "localhost" {
            return .refused("Links to files on another computer (\(host)) are not opened.")
        }

        // Resolve local file URL
        let resolved: URL
        if url.isFileURL {
            // Strip any fragment before resolving the path
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.fragment = nil
            let pathOnly = components?.url ?? url
            resolved = pathOnly.resolvingSymlinksInPath().standardizedFileURL
        } else {
            let docDir = documentURL.deletingLastPathComponent()
            guard let rel = URL(string: raw, relativeTo: docDir) else {
                return .notFound("Cannot resolve: \(raw)")
            }
            resolved = rel.resolvingSymlinksInPath().standardizedFileURL
        }

        guard FileManager.default.fileExists(atPath: resolved.path) else {
            return .notFound("File not found: \(resolved.lastPathComponent)")
        }

        let ext = resolved.pathExtension.lowercased()
        let isMarkdown = ext == "md" || ext == "markdown"

        if received {
            let folder = LocalImagePolicy.realPath(documentURL.deletingLastPathComponent())
            guard isMarkdown, LocalImagePolicy.isInside(LocalImagePolicy.realPath(resolved), root: folder) else {
                return .refused("Not opened: \(resolved.lastPathComponent). This document came from another "
                    + "computer, and the link is to a file on this one.")
            }
        }

        if isMarkdown { return .openMarkdown(resolved) }
        return isSafeToOpen(resolved) ? .openWithDefaultApp(resolved) : .showInFinder(resolved)
    }

    /// Whether opening the file only shows it. A document may lie in a cloned
    /// repository beside a setup.command, and one click must not run that.
    /// Scripts count as programs: terminal apps run them. An unknown type does
    /// too, as macOS knows none for screen savers and the like.
    static func isSafeToOpen(_ file: URL) -> Bool {
        let sourceUnknownToMacOS = ["go", "rs", "tex"]
        if sourceUnknownToMacOS.contains(file.pathExtension.lowercased()) { return true }
        guard let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        if type == .data { return true }  // no extension, and not executable
        let shown: [UTType] = [.text, .image, .audiovisualContent, .compositeContent, .spreadsheet,
                               .presentation, .folder]
        let run: [UTType] = [.script, .executable, .application, .package]
        return shown.contains { type.conforms(to: $0) } && !run.contains { type.conforms(to: $0) }
    }
}
