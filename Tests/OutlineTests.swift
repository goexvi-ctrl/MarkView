import Testing
import Foundation
@testable import MarkViewCore

@Suite("Outline")
struct OutlineTests {

    private func headings(_ levels: Int...) -> [OutlineHeading] {
        levels.enumerated().map { OutlineHeading(level: $1, title: "\($0)") }
    }

    @Test("Depth counts the headings above, not the levels")
    func depths() {
        #expect(OutlineHeading.depths(headings(1, 2, 4, 2, 3, 1)) == [0, 1, 2, 1, 2, 0])
        #expect(OutlineHeading.depths(headings(3, 2, 1, 6, 6)) == [0, 0, 0, 1, 1])
        #expect(OutlineHeading.depths([]) == [])
    }

    @Test("Tree")
    func tree() {
        func text(_ items: [OutlineItem]) -> String {
            items.map { $0.children.isEmpty ? $0.title : "\($0.title)(\(text($0.children)))" }.joined(separator: " ")
        }
        let (all, roots) = OutlineItem.tree(headings(3, 1, 2, 4, 4, 2, 1))
        #expect(text(roots) == "0 1(2(3 4) 5) 6")
        #expect(all.map(\.index) == Array(0..<7))
        #expect(all[4].parent === all[2] && all[2].parent === all[1] && all[1].parent == nil)
    }

    @Test("What the page sends")
    func parse() {
        let page: [String: Any] = [
            "headings": [["level": 1, "title": "A"], ["level": "x"], ["level": 2, "title": "B"]], "current": 1,
        ]
        let (found, current) = OutlineHeading.parse(page)
        #expect(found == [OutlineHeading(level: 1, title: "A"), OutlineHeading(level: 2, title: "B")])
        #expect(current == 1)
        for index in [-1, 2] {
            #expect(OutlineHeading.parse(page.merging(["current": index]) { $1 }).current == nil)
        }
        #expect(OutlineHeading.parse(nil).headings.isEmpty)
    }
}
