import Foundation

// Marks what differs between two documents, for the comparison view.
//
// It compares the rendered pages, not their Markdown. Marks put into Markdown
// end up around "#", "|" or "[x](y)", which then mean nothing any more, and a
// text file would show them. In a page they go around the words inside of the
// elements, so a changed heading is still a heading.
//
// The input is what MarkdownRenderer returns, so already sanitized; all that is
// added are <del class="diff-removed"> or <ins class="diff-added"> around text,
// and those classes on elements that are one thing: formulas, images,
// checkboxes and rules. Code is marked like text. compare.js moves those marks
// out of the way of highlight.js and Mermaid.
//
// To step from change to change, marks carry the number of theirs in
// data-change. On a side where nothing is marked for a change, an empty
// <span class="diff-place"> says where that would be.
//
// A word counts as changed also if only its looks did, say bold or the level of
// the heading it is in. Pure Foundation; time is about linear in the size of the
// documents, which may be hostile.
enum DiffAnnotator {

    struct Comparison {
        var left: String
        var right: String
        /// Whether anything was marked. Sources can differ and look the same.
        var hasMarks: Bool
    }

    /// Marks the differences between two rendered bodies. With
    /// `comparingFormat` false only the text counts, for a Markdown document
    /// beside a text file. `math`: whether the page will typeset \(...\).
    static func compare(left: String, right: String, comparingFormat: Bool = true, math: Bool = true) -> Comparison {
        var ids = TokenIDs()
        let l = Page(left, ids: &ids, comparingFormat: comparingFormat, math: math)
        let r = Page(right, ids: &ids, comparingFormat: comparingFormat, math: math)

        // First whole blocks and lines, then the words between those that are
        // the same. That is fast, and words do not match across the document.
        var blockIDs: [[Int]: Int] = [:]
        func number(_ page: Page) -> [Int] {
            page.blocks.map { block in
                let words = page.tokens[block].map(\.id)
                if let id = blockIDs[words] { return id }
                blockIDs[words] = blockIDs.count
                return blockIDs.count - 1
            }
        }
        let same = matches(number(l), number(r))

        var leftChanged = Array(repeating: true, count: l.tokens.count)
        var rightChanged = Array(repeating: true, count: r.tokens.count)
        let leftWords = l.tokens.map(\.id), rightWords = r.tokens.map(\.id)
        var i = 0, j = 0  // tokens dealt with
        for (a, b) in same + [(l.blocks.count, r.blocks.count)] {
            let atEnd = a == l.blocks.count
            let blockA = atEnd ? leftWords.count..<leftWords.count : l.blocks[a]
            let blockB = atEnd ? rightWords.count..<rightWords.count : r.blocks[b]
            for (x, y) in matches(Array(leftWords[i..<blockA.lowerBound]), Array(rightWords[j..<blockB.lowerBound])) {
                leftChanged[i + x] = false
                rightChanged[j + y] = false
            }
            for x in blockA { leftChanged[x] = false }
            for y in blockB { rightChanged[y] = false }
            i = blockA.upperBound
            j = blockB.upperBound
        }

        moveToBlockStarts(&leftChanged, l)
        moveToBlockStarts(&rightChanged, r)

        let (leftNumbers, rightNumbers) = numberChanges(l, leftChanged, r, rightChanged)
        return Comparison(
            left: l.marked(leftNumbers, tag: "del", cssClass: "diff-removed"),
            right: r.marked(rightNumbers, tag: "ins", cssClass: "diff-added"),
            hasMarks: leftChanged.contains(true) || rightChanged.contains(true))
    }

    /// "a b" to "a c / a b" can be taken as "a [c / a] b" or as "[a c] / a b".
    /// Moves marks back to where a block starts if they can be, for the second.
    private static func moveToBlockStarts(_ changed: inout [Bool], _ page: Page) {
        let tokens = page.tokens, isBlockStart = page.isBlockStart
        var start = 0
        while start < tokens.count {
            guard changed[start] else { start += 1; continue }
            var end = start
            while end < tokens.count, changed[end] { end += 1 }
            var s = start, e = end
            while !isBlockStart[s], s > 0, !changed[s - 1], tokens[s - 1].id == tokens[e - 1].id {
                s -= 1
                e -= 1
            }
            if s < start, isBlockStart[s] {
                for t in s..<start { changed[t] = true }
                for t in e..<end { changed[t] = false }
            }
            start = end
        }
    }

    // MARK: - Changes to step through

    /// Which change the tokens of one page belong to.
    private struct Numbers {
        var ofToken: [Int]  // from 1 on; 0 if unchanged
        var places: [(offset: Int, number: Int)] = []  // where changes of the other page only would be
    }

    /// What is marked without a word unchanged between is one change, and so are
    /// changes in one paragraph, one table row, or lines of code that follow
    /// each other.
    private static func numberChanges(_ l: Page, _ leftChanged: [Bool], _ r: Page, _ rightChanged: [Bool])
        -> (left: Numbers, right: Numbers) {
        // The unchanged tokens are the same ones on both sides, in the same order.
        var runs: [(left: Range<Int>, right: Range<Int>)] = []
        var i = 0, j = 0
        while true {
            let (startI, startJ) = (i, j)
            while i < leftChanged.count, leftChanged[i] { i += 1 }
            while j < rightChanged.count, rightChanged[j] { j += 1 }
            if i > startI || j > startJ { runs.append((startI..<i, startJ..<j)) }
            guard i < leftChanged.count, j < rightChanged.count else { break }
            i += 1
            j += 1
        }

        var left = Numbers(ofToken: Array(repeating: 0, count: leftChanged.count))
        var right = Numbers(ofToken: Array(repeating: 0, count: rightChanged.count))
        var number = 0
        var k = 0
        while k < runs.count {
            number += 1
            let first = k
            while k + 1 < runs.count, belongTogether(l, runs[k].left, runs[k + 1].left, r, runs[k].right, runs[k + 1].right) {
                k += 1
            }
            for run in runs[first...k] {
                for t in run.left { left.ofToken[t] = number }
                for t in run.right { right.ofToken[t] = number }
            }
            if runs[first...k].allSatisfy(\.left.isEmpty),
               let offset = l.place(before: runs[first].left.lowerBound, for: runs[first].right.lowerBound, of: r) {
                left.places.append((offset, number))
            }
            if runs[first...k].allSatisfy(\.right.isEmpty),
               let offset = r.place(before: runs[first].right.lowerBound, for: runs[first].left.lowerBound, of: l) {
                right.places.append((offset, number))
            }
            k += 1
        }
        return (left, right)
    }

    /// Whether two runs of marks, with unchanged tokens between, are one change.
    private static func belongTogether(_ l: Page, _ a: Range<Int>, _ nextA: Range<Int>,
                                       _ r: Page, _ b: Range<Int>, _ nextB: Range<Int>) -> Bool {
        // How many blocks start after the first run, up to the second: with none
        // both are in one block, with one in two that follow each other.
        let starts = min(l.blockStarts(in: a.upperBound...nextA.lowerBound), r.blockStarts(in: b.upperBound...nextB.lowerBound))
        if starts == 0 { return true }

        func group(_ page: Page, _ run: Range<Int>, _ next: Range<Int>) -> Token.Group? {
            guard let group = page.tokens[run.upperBound].group,
                  page.tokens[next.lowerBound - 1].group == group,
                  run.isEmpty || page.tokens[run.upperBound - 1].group == group,
                  next.isEmpty || page.tokens[next.lowerBound].group == group else { return nil }
            return group
        }
        switch (group(l, a, nextA), group(r, b, nextB)) {
        case (.row, .row): return true
        case (.pre, .pre): return starts == 1
        default: return false
        }
    }

    /// How many lines of the left text are not in the right one, and the other
    /// way around. The kind of line ending does not matter.
    static func changedLines(left: String, right: String) -> (removed: Int, added: Int) {
        var ids: [Substring: Int] = [:]
        func number(_ text: String) -> [Int] {
            text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
                if let id = ids[line] { return id }
                ids[line] = ids.count
                return ids.count - 1
            }
        }
        let l = number(left), r = number(right)
        let same = matches(l, r).count
        return (l.count - same, r.count - same)
    }

    // MARK: - Longest common subsequence

    /// Above this many cells for the exact method, texts are first split at
    /// what occurs once in both.
    private static let cellLimit = 2_000_000

    /// Pairs of indices of equal elements, both ascending: the longest such list
    /// unless the inputs are large and very different.
    static func matches(_ a: [Int], _ b: [Int]) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        match(a, 0..<a.count, b, 0..<b.count, depth: 0, into: &out)
        return out
    }

    private static func match(_ a: [Int], _ ra: Range<Int>, _ b: [Int], _ rb: Range<Int>, depth: Int,
                              into out: inout [(Int, Int)]) {
        var (lowA, highA, lowB, highB) = (ra.lowerBound, ra.upperBound, rb.lowerBound, rb.upperBound)
        while lowA < highA, lowB < highB, a[lowA] == b[lowB] {
            out.append((lowA, lowB))
            lowA += 1
            lowB += 1
        }
        while lowA < highA, lowB < highB, a[highA - 1] == b[highB - 1] {
            highA -= 1
            highB -= 1
        }

        if lowA < highA, lowB < highB {
            if (highA - lowA) * (highB - lowB) <= cellLimit {
                matchExactly(a, lowA..<highA, b, lowB..<highB, into: &out)
            } else if depth < 8 {
                var (nextA, nextB) = (lowA, lowB)
                for (x, y) in anchors(a, lowA..<highA, b, lowB..<highB) {
                    match(a, nextA..<x, b, nextB..<y, depth: depth + 1, into: &out)
                    out.append((x, y))
                    (nextA, nextB) = (x + 1, y + 1)
                }
                if nextA > lowA {
                    match(a, nextA..<highA, b, nextB..<highB, depth: depth + 1, into: &out)
                }
            }
        }
        for k in 0..<(ra.upperBound - highA) { out.append((highA + k, highB + k)) }
    }

    private static func matchExactly(_ a: [Int], _ ra: Range<Int>, _ b: [Int], _ rb: Range<Int>,
                                     into out: inout [(Int, Int)]) {
        let m = ra.count, n = rb.count, width = n + 1
        // length[i * width + j]: of the best for a from i on and b from j on.
        var length = [Int32](repeating: 0, count: (m + 1) * width)
        length.withUnsafeMutableBufferPointer { length in
            for i in stride(from: m - 1, through: 0, by: -1) {
                let x = a[ra.lowerBound + i]
                for j in stride(from: n - 1, through: 0, by: -1) {
                    length[i * width + j] = x == b[rb.lowerBound + j]
                        ? length[(i + 1) * width + j + 1] + 1
                        : max(length[(i + 1) * width + j], length[i * width + j + 1])
                }
            }
        }
        var i = 0, j = 0
        while i < m, j < n {
            if a[ra.lowerBound + i] == b[rb.lowerBound + j] {
                out.append((ra.lowerBound + i, rb.lowerBound + j))
                i += 1
                j += 1
            } else if length[(i + 1) * width + j] >= length[i * width + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
    }

    /// Elements that occur once in either range, as many as are in the same
    /// order in both ("patience diff").
    private static func anchors(_ a: [Int], _ ra: Range<Int>, _ b: [Int], _ rb: Range<Int>) -> [(Int, Int)] {
        func onlyPlaces(_ s: [Int], _ range: Range<Int>) -> [Int: Int] {
            var places: [Int: Int] = [:]
            for i in range { places[s[i]] = places[s[i]] == nil ? i : -1 }
            return places
        }
        let inA = onlyPlaces(a, ra), inB = onlyPlaces(b, rb)
        let pairs = ra.compactMap { i -> (Int, Int)? in
            guard inA[a[i]] == i, let j = inB[a[i]], j >= 0 else { return nil }
            return (i, j)
        }

        // The longest ascending run of the second numbers.
        var ends: [Int] = []  // ends[k]: the pair that best ends a run of k + 1
        var before = Array(repeating: -1, count: pairs.count)
        for (p, pair) in pairs.enumerated() {
            var low = 0, high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if pairs[ends[middle]].1 < pair.1 { low = middle + 1 } else { high = middle }
            }
            if low > 0 { before[p] = ends[low - 1] }
            if low == ends.count { ends.append(p) } else { ends[low] = p }
        }
        var run: [(Int, Int)] = []
        var p = ends.last ?? -1
        while p >= 0 {
            run.append(pairs[p])
            p = before[p]
        }
        return run.reversed()
    }

    // MARK: - Pages

    /// Numbers for tokens, the same for the same token of either page.
    private struct TokenIDs {
        private struct Look: Hashable {
            var styles: Int
            var link: String
            var block: String
        }
        private struct Key: Hashable {
            var look: Int
            var text: String
        }
        private var looks: [Look: Int] = [:]
        private var tokens: [Key: Int] = [:]

        mutating func look(styles: Int, link: String, block: String) -> Int {
            let look = Look(styles: styles, link: link, block: block)
            if let id = looks[look] { return id }
            looks[look] = looks.count + 1
            return looks.count
        }

        mutating func token(_ text: String, look: Int) -> Int {
            let key = Key(look: look, text: text)
            if let id = tokens[key] { return id }
            tokens[key] = tokens.count
            return tokens.count - 1
        }
    }

    private struct Token {
        enum Mark {
            case text                  // an element around it
            case attribute(at: Int)    // a class attribute, to be put there
            case classValue(at: Int)   // a class more, at the end of the value
        }
        var id: Int
        var range: Range<Int>
        var mark: Mark
        /// The piece of text between two tags it is in.
        var piece: Int
        /// Where the text or the element ends.
        var end: Int
        /// The table row or the code it is in.
        var group: Group?

        enum Group: Equatable { case row(Int), pre(Int) }
    }

    private struct Page {
        let bytes: [UInt8]
        private(set) var tokens: [Token] = []
        /// Tokens of a paragraph, heading, table cell, line of code, ...
        private(set) var blocks: [Range<Int>] = []
        private(set) var isBlockStart: [Bool] = []

        private let comparingFormat: Bool
        private let math: Bool
        private var piece = 0
        private var blockStart = 0

        // What the current position is in.
        private var styleDepth = [Int](repeating: 0, count: 9)
        private var link = ""
        private var inBacklink = false
        private var containers: [(name: String, look: String)] = []
        private var containerDepth: [String: Int] = [:]
        private var look: Int?  // nil: to be looked up
        private var atLineStart = false
        private var group: Token.Group?
        private var groupCount = 0

        private static let styles: [String: Int] = [
            "em": 0, "i": 0, "strong": 1, "b": 1, "del": 2, "s": 2, "strike": 2, "ins": 3, "u": 3,
            "code": 4, "tt": 4, "sub": 5, "sup": 6, "kbd": 7, "mark": 8,
        ]
        private static let otherInline: Set<String> = ["a", "span", "abbr", "img", "input"]
        private static let containerNames: Set<String> = [
            "h1", "h2", "h3", "h4", "h5", "h6", "pre", "ul", "ol", "li", "blockquote", "td", "th", "dt", "dd", "summary",
        ]
        /// Their content is not HTML, or not text. Only with "Allow unsafe HTML".
        private static let opaque: Set<String> = [
            "script", "style", "textarea", "title", "noscript", "iframe", "svg", "math", "select", "template",
        ]

        init(_ html: String, ids: inout TokenIDs, comparingFormat: Bool, math: Bool) {
            bytes = Array(html.utf8)
            self.comparingFormat = comparingFormat
            self.math = math

            var i = 0
            while i < bytes.count {
                if startsTag(at: i) {
                    guard let end = readTag(at: i, ids: &ids) else { break }  // the rest is no page
                    piece += 1
                    i = end
                } else {
                    var end = i + 1
                    while end < bytes.count, !startsTag(at: end) { end += 1 }
                    readText(i..<end, ids: &ids)
                    i = end
                }
            }
            endBlock()
            isBlockStart = Array(repeating: false, count: tokens.count)
            for block in blocks { isBlockStart[block.lowerBound] = true }
        }

        private mutating func endBlock() {
            if blockStart < tokens.count { blocks.append(blockStart..<tokens.count) }
            blockStart = tokens.count
        }

        private mutating func add(_ text: String, _ range: Range<Int>, _ mark: Token.Mark, end: Int? = nil,
                                  ids: inout TokenIDs) {
            // Numbers and targets of these links back from a footnote change
            // with every footnote before them.
            if inBacklink { return }
            if look == nil {
                look = !comparingFormat ? 0 : ids.look(
                    styles: styleDepth.enumerated().reduce(0) { $1.element > 0 ? $0 | 1 << $1.offset : $0 },
                    link: link, block: containers.last?.look ?? "")
            }
            tokens.append(Token(id: ids.token(text, look: look!), range: range, mark: mark, piece: piece,
                                end: end ?? range.upperBound, group: group))
        }

        private func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

        // MARK: Tags

        private static func isLetter(_ b: UInt8) -> Bool { (0x61...0x7A).contains(b | 0x20) }

        private func startsTag(at i: Int) -> Bool {
            guard bytes[i] == UInt8(ascii: "<"), i + 1 < bytes.count else { return false }
            let next = bytes[i + 1]
            return Self.isLetter(next) || next == UInt8(ascii: "/") || next == UInt8(ascii: "!")
        }

        private func find(_ needle: String, from start: Int) -> Int? {
            let needle = Array(needle.utf8)
            var i = start
            while i + needle.count <= bytes.count {
                if zip(bytes[i...], needle).allSatisfy({ b, n in
                    b == n || ((0x41...0x5A).contains(b) && b | 0x20 == n)
                }) { return i }
                i += 1
            }
            return nil
        }

        /// Takes in the tag at `start`, and returns where to go on. nil if it
        /// does not end.
        private mutating func readTag(at start: Int, ids: inout TokenIDs) -> Int? {
            if bytes[start...].starts(with: "<!--".utf8) { return find("-->", from: start + 4).map { $0 + 3 } }

            var end = start + 1, quote: UInt8?
            while end < bytes.count, quote != nil || bytes[end] != UInt8(ascii: ">") {
                let b = bytes[end]
                if quote == b { quote = nil }
                else if quote == nil, b == UInt8(ascii: "\"") || b == UInt8(ascii: "'") { quote = b }
                end += 1
            }
            guard end < bytes.count else { return nil }
            end += 1

            let isClosing = bytes[start + 1] == UInt8(ascii: "/")
            let nameStart = start + (isClosing ? 2 : 1)
            var nameEnd = nameStart
            while Self.isLetter(bytes[nameEnd]) || (0x30...0x39).contains(bytes[nameEnd]) { nameEnd += 1 }
            let name = string(nameStart..<nameEnd).lowercased()

            if !isClosing, Self.opaque.contains(name) {
                return find("</\(name)", from: end)
            }
            if !isClosing, let formulaEnd = readFormula(tag: start..<end, name: name, ids: &ids) {
                return formulaEnd
            }

            if let style = Self.styles[name] {
                if !isClosing { styleDepth[style] += 1 } else if styleDepth[style] > 0 { styleDepth[style] -= 1 }
                look = nil
            } else if name == "a" {
                let tag = string(start..<end)
                link = isClosing ? "" : tag
                inBacklink = !isClosing && tag.contains("class=\"footnote-backref\"")
                look = nil
            } else if name == "img" || name == "input" || name == "hr" {
                if name == "hr" { endBlock() }
                add(string(start..<end), start..<end, .attribute(at: nameEnd), ids: &ids)
                if name == "hr" { endBlock() }
            } else if !Self.otherInline.contains(name) {
                endBlock()
                if Self.containerNames.contains(name) { enterOrLeave(name, isClosing: isClosing) }
            }
            if name == "pre" || name == "tr" {
                groupCount += 1
                group = isClosing ? nil : name == "tr" ? .row(groupCount) : .pre(groupCount)
            }
            if name == "pre" || name == "code" { atLineStart = true }
            return end
        }

        private mutating func enterOrLeave(_ name: String, isClosing: Bool) {
            look = nil
            if !isClosing {
                // Bullets and numbers look different.
                containers.append((name, name == "li" ? "li in \(containers.last?.name ?? "")" : name))
                containerDepth[name, default: 0] += 1
            } else if containerDepth[name, default: 0] > 0 {
                while let last = containers.popLast() {
                    containerDepth[last.name]! -= 1
                    if last.name == name { break }
                }
            }
        }

        /// The formulas MarkdownRenderer marks are typeset from their text, so
        /// nothing may be put into them.
        private mutating func readFormula(tag: Range<Int>, name: String, ids: inout TokenIDs) -> Int? {
            let isInline = name == "span"
            guard isInline || name == "div",
                  bytes[tag].elementsEqual((isInline ? "<span class=\"math-inline\">" : "<div class=\"math-display\">").utf8)
            else { return nil }
            var end = tag.upperBound
            while end < bytes.count, bytes[end] != UInt8(ascii: "<") { end += 1 }
            let closing = isInline ? "</span>" : "</div>"
            guard bytes[end...].starts(with: closing.utf8) else { return nil }
            if !isInline { endBlock() }
            add(string(tag.lowerBound..<end), tag.lowerBound..<end, .classValue(at: tag.upperBound - 2),
                end: end + closing.utf8.count, ids: &ids)
            if !isInline { endBlock() }
            return end + closing.utf8.count
        }

        // MARK: Text

        private static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || (0x09...0x0D).contains(b) }

        private mutating func readText(_ range: Range<Int>, ids: inout TokenIDs) {
            let isPre = containerDepth["pre", default: 0] > 0
            let hasTeX = math && !isPre && styleDepth[4] == 0
            var noEnd: Set<UInt8> = []  // of "\)" and "\]", those not to be found any more
            var i = range.lowerBound
            var indent = i

            while i < range.upperBound {
                if Self.isSpace(bytes[i]) {
                    if isPre, bytes[i] == UInt8(ascii: "\n") {
                        endBlock()
                        atLineStart = true
                        indent = i + 1
                    }
                    i += 1
                    continue
                }

                // In code and text files the indentation belongs to a line.
                let start = isPre && atLineStart && comparingFormat ? indent : i
                atLineStart = false
                while i < range.upperBound, !Self.isSpace(bytes[i]) {
                    // math.js looks for \(...\) and \[...\] in the text.
                    if hasTeX, bytes[i] == UInt8(ascii: "\\"), i + 1 < range.upperBound,
                       bytes[i + 1] == UInt8(ascii: "(") || bytes[i + 1] == UInt8(ascii: "[") {
                        let close = bytes[i + 1] == UInt8(ascii: "(") ? UInt8(ascii: ")") : UInt8(ascii: "]")
                        if !noEnd.contains(close) {
                            var j = i + 2
                            while j + 1 < range.upperBound, bytes[j] != UInt8(ascii: "\\") || bytes[j + 1] != close { j += 1 }
                            if j + 1 < range.upperBound {
                                i = j + 2
                                continue
                            }
                            noEnd.insert(close)
                        }
                    }
                    i += 1
                }
                add(string(start..<i), start..<i, .text, ids: &ids)
            }
        }

        // MARK: Marking

        func marked(_ numbers: Numbers, tag: String, cssClass: String) -> String {
            var pieces = numbers.places.map {
                (offset: $0.offset, text: "<span class=\"diff-place\" data-change=\"\($0.number)\"></span>")
            }
            var t = 0
            while t < tokens.count {
                let number = numbers.ofToken[t]
                guard number > 0 else { t += 1; continue }
                switch tokens[t].mark {
                case .attribute(let place):
                    pieces.append((place, " class=\"\(cssClass)\" data-change=\"\(number)\""))
                case .classValue(let place):
                    // The quote after it is there already.
                    pieces.append((place, " \(cssClass)\" data-change=\"\(number)"))
                case .text:
                    // One mark for words in a row, with the spaces between them.
                    pieces.append((tokens[t].range.lowerBound, "<\(tag) class=\"\(cssClass)\" data-change=\"\(number)\">"))
                    let piece = tokens[t].piece
                    while t + 1 < tokens.count, numbers.ofToken[t + 1] == number, tokens[t + 1].piece == piece { t += 1 }
                    pieces.append((tokens[t].range.upperBound, "</\(tag)>"))
                }
                t += 1
            }

            // No two are at the same offset: a place is beside unchanged tokens.
            pieces.sort { $0.offset < $1.offset }
            var out: [UInt8] = []
            out.reserveCapacity(bytes.count + pieces.reduce(0) { $0 + $1.text.utf8.count })
            var copied = 0
            for piece in pieces {
                out += bytes[copied..<piece.offset]
                out += piece.text.utf8
                copied = piece.offset
            }
            out += bytes[copied...]
            return String(decoding: out, as: UTF8.self)
        }

        // MARK: Steps

        /// Of the tokens in `range`, how many start a block. So does the end.
        func blockStarts(in range: ClosedRange<Int>) -> Int {
            range.reduce(0) { $0 + ($1 == tokens.count || isBlockStart[$1] ? 1 : 0) }
        }

        /// Where, before token `t`, something is missing that starts with token
        /// `first` of the other page. nil if this page is empty.
        func place(before t: Int, for first: Int, of other: Page) -> Int? {
            if t > 0, t == tokens.count || !other.isBlockStart[first] { return tokens[t - 1].end }
            return t < tokens.count ? tokens[t].range.lowerBound : nil
        }
    }
}
