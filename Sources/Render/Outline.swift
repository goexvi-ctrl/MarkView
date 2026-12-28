import Foundation

// The headings of a document, for the sidebar on the Mac and the list on the
// iPad. The page finds them (outline() in app.js) and knows them by index.

struct OutlineHeading: Equatable, Sendable {
    let level: Int  // 1...6
    let title: String

    /// The headings and the index of the current one, or nil, from outline().
    static func parse(_ result: Any?) -> (headings: [OutlineHeading], current: Int?) {
        let page = result as? [String: Any]
        let headings = (page?["headings"] as? [[String: Any]] ?? []).compactMap { entry -> OutlineHeading? in
            guard let level = entry["level"] as? Int, let title = entry["title"] as? String else { return nil }
            return OutlineHeading(level: level, title: title)
        }
        let current = page?["current"] as? Int
        return (headings, current.flatMap { headings.indices.contains($0) ? $0 : nil })
    }

    /// How deep each heading lies under others. A level that is skipped does
    /// not count: an h4 right under an h2 is one deeper, not two.
    static func depths(_ headings: [OutlineHeading]) -> [Int] {
        var open: [Int] = []  // levels
        return headings.map { heading in
            while let last = open.last, last >= heading.level { open.removeLast() }
            defer { open.append(heading.level) }
            return open.count
        }
    }
}

/// A heading with those under it.
final class OutlineItem {
    let index: Int
    let title: String
    private(set) var children: [OutlineItem] = []
    private(set) weak var parent: OutlineItem?

    private init(index: Int, title: String) {
        self.index = index
        self.title = title
    }

    /// `all` is in document order; `roots` are the ones with no parent.
    static func tree(_ headings: [OutlineHeading]) -> (all: [OutlineItem], roots: [OutlineItem]) {
        var all: [OutlineItem] = [], roots: [OutlineItem] = []
        var open: [OutlineItem] = []
        for (index, (heading, depth)) in zip(headings, OutlineHeading.depths(headings)).enumerated() {
            let item = OutlineItem(index: index, title: heading.title)
            open.removeSubrange(depth...)
            if let parent = open.last {
                item.parent = parent
                parent.children.append(item)
            } else {
                roots.append(item)
            }
            open.append(item)
            all.append(item)
        }
        return (all, roots)
    }
}
