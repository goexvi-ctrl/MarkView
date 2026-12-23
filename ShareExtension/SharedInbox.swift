import Foundation

// SharedInbox passes documents from the share extension to the app through
// their app group. The extension puts each file in a directory of its own,
// staged under a dot name and renamed when complete; the app moves the files
// to its temporary directory and opens them as tabs that delete them on
// close. Compiled into both MarkViewPad and MarkViewShare.
enum SharedInbox {
    static let group = "group.com.kryslix.markview"

    // openURL brings the app forward. It carries nothing: what to open is
    // whatever the inbox holds.
    static let openURL = URL(string: "markview://shared")!

    static func isOpenURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "markview" && url.host?.lowercased() == "shared"
    }

    // The group is shared with iPadSSH, which stages its own documents there.
    private static var inbox: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("ShareInbox", isDirectory: true)
    }

    // put copies the file at source into the inbox under name.
    static func put(_ source: URL, name: String) throws {
        guard let inbox else { throw CocoaError(.fileNoSuchFile) }
        let fm = FileManager.default
        let id = UUID().uuidString
        let staged = inbox.appendingPathComponent("." + id, isDirectory: true)
        try fm.createDirectory(at: staged, withIntermediateDirectories: true)
        do {
            try fm.copyItem(at: source, to: staged.appendingPathComponent(safe(name)))
            try fm.moveItem(at: staged, to: inbox.appendingPathComponent(id, isDirectory: true))
        } catch {
            try? fm.removeItem(at: staged)
            throw error
        }
    }

    // take empties the inbox and returns the documents to open, each in a
    // directory of its own so that two of the same name can both be open.
    static func take() -> [URL] {
        let fm = FileManager.default
        guard let inbox,
              let dirs = try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil,
                                                     options: .skipsHiddenFiles),
              !dirs.isEmpty else { return [] }
        let shared = temporary
        try? fm.createDirectory(at: shared, withIntermediateDirectories: true)
        var out: [URL] = []
        for dir in dirs {
            let dest = shared.appendingPathComponent(dir.lastPathComponent, isDirectory: true)
            do {
                try fm.moveItem(at: dir, to: dest)
                out += try fm.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil)
            } catch {
                NSLog("MarkView: shared document: %@", error.localizedDescription)
            }
        }
        return out
    }

    // removeOld deletes documents left by tabs that were open when the app
    // last ended. Tabs do not outlive the app, so at launch none is in use.
    static func removeOld() {
        try? FileManager.default.removeItem(at: temporary)
    }

    private static var temporary: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Shared", isDirectory: true)
    }

    // safe makes a name from a URL or another app usable as one path element.
    private static func safe(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "/", with: "-")
            .components(separatedBy: .controlCharacters).joined()
        while s.hasPrefix(".") { s.removeFirst() }
        while s.utf8.count > 200 { s.removeFirst() } // keeps the extension
        return s.isEmpty ? "Shared.md" : s
    }
}
