import Foundation

/// Finds the code and math regions of Markdown source before cmark sees it.
/// Used to protect math (MarkdownRenderer) and to keep diff markup out of both
/// (DiffAnnotator). Offsets are into `bytes`, the UTF-8 of the source.
///
/// A region must not run past the block it starts in. cmark ends a code span at
/// the end of its paragraph or list item; a scanner that goes on looking pairs
/// one stray backtick with the next item's, and from there to the end of the
/// file takes code for text and text for code.
struct MarkdownScanner {
    let bytes: [UInt8]

    /// Fenced code blocks, by offset of the opening fence. The value is the
    /// offset just past the closing fence (the end of the text if there is none).
    private var fences: [Int: Int] = [:]
    /// Offsets of the lines that start a new block, ascending.
    private var blockStarts: [Int] = []
    /// Offsets of the blank lines, ascending.
    private var blankLines: [Int] = []
    /// All lines, ascending.
    private var lines: [Line] = []

    private struct Line {
        let start: Int
        var isQuoted = false    // starts with ">"
        var isTableRow = false  // starts with "|", after any list or quote marker
    }
    /// By closing delimiter: there is none before this offset. Without it, a
    /// text of "\( \( \( ..." is searched to its end from every "\(".
    private var noCloseBefore: [[UInt8]: Int] = [:]
    /// Offset of each "{" to that of its "}" in the same block.
    private var braces: [Int: Int] = [:]

    private static let backtick = UInt8(ascii: "`")
    private static let dollar = UInt8(ascii: "$")
    private static let newline = UInt8(ascii: "\n")

    init(_ source: String) {
        bytes = Array(source.utf8)
        findBlocks()
        if bytes.contains(Self.dollar) { findBraces() }
    }

    // MARK: - Regions starting at an offset

    /// End of the fenced code block whose opening fence is at `i`. The newline
    /// after the closing fence is not part of the block.
    func fencedBlockEnd(at i: Int) -> Int? { fences[i] }

    /// End of the run of backticks at `i`.
    func backtickRunEnd(at i: Int) -> Int {
        var j = i
        while j < bytes.count, bytes[j] == Self.backtick { j += 1 }
        return j
    }

    /// End of the code span whose opening backticks are at `i`: the next run of
    /// exactly as many, in the same block.
    func codeSpanEnd(at i: Int) -> Int? {
        let open = backtickRunEnd(at: i)
        let length = open - i
        // cmark's own limit (MAXBACKTICKS). It also bounds the time taken by
        // runs that have no match.
        guard (1...80).contains(length) else { return nil }
        let limit = Self.first(in: blockStarts, after: i) ?? bytes.count
        var j = open
        while j < limit {
            guard bytes[j] == Self.backtick else { j += 1; continue }
            let end = backtickRunEnd(at: j)
            if end - j == length { return end }
            j = end
        }
        return nil
    }

    /// End of the $$...$$ at `i`.
    mutating func displayMathEnd(at i: Int) -> Int? {
        delimitedEnd(at: i, open: "$$", close: "$$")
    }

    /// End of the region at `i` that starts with `open` and runs to `close`. It
    /// holds no blank line (LaTeX allows none, and one would end the HTML block
    /// that protects the math) and no code span.
    mutating func delimitedEnd(at i: Int, open: StaticString, close: StaticString) -> Int? {
        let open = Array("\(open)".utf8), close = Array("\(close)".utf8)
        guard has(open, at: i), i >= noCloseBefore[close, default: 0] else { return nil }
        let limit = Self.first(in: blankLines, after: i) ?? bytes.count
        var j = i + open.count
        while j < limit {
            if has(close, at: j) { return j + close.count }
            if bytes[j] == Self.backtick {
                if codeSpanEnd(at: j) != nil { break }
                j = backtickRunEnd(at: j)
            } else {
                j += 1
            }
        }
        noCloseBefore[close] = j
        return nil
    }

    /// End of the $...$ at `i`. Nothing in Markdown says whether a dollar sign
    /// is money, a shell variable or math, so this follows Pandoc's rules:
    /// - the opening "$" has no white space after it;
    /// - the closing "$" has none before it, and no digit or letter after it
    ///   (the letter is our own rule, for "$HOME/$USER");
    /// - the first "$" after the opening one closes it or there is no formula.
    /// A formula stays in its block, and its braces must balance, as in TeX.
    mutating func inlineMathEnd(at i: Int) -> Int? {
        guard bytes[i] == Self.dollar, i + 1 < bytes.count,
              !Self.isSpace(bytes[i + 1]), bytes[i + 1] != Self.dollar else { return nil }
        let limit = Self.first(in: blockStarts, after: i) ?? bytes.count
        let line = self.line(at: i)
        // Takes linear time over the whole text: an opening "$" does not look
        // past the next one, nor out of the braces it is in.
        var j = i + 1
        while j < limit {
            switch bytes[j] {
            case Self.dollar:
                let after = j + 1 < bytes.count ? bytes[j + 1] : Self.newline
                return Self.isSpace(bytes[j - 1]) || Self.isLetterOrDigit(after) ? nil : j + 1
            case UInt8(ascii: "\\"):
                j += 2
            case UInt8(ascii: "{"):
                guard let close = braces[j] else { return nil }
                j = close + 1
            case UInt8(ascii: "}"):
                return nil
            case UInt8(ascii: "|") where line.isTableRow:
                return nil  // the end of the table cell
            case UInt8(ascii: "<") where j + 1 < bytes.count && bytes[j + 1] == UInt8(ascii: "/"):
                return nil  // an HTML tag, such as those DiffAnnotator adds
            case Self.backtick:
                if codeSpanEnd(at: j) != nil { return nil }
                j = backtickRunEnd(at: j)
            case Self.newline:
                j = line.isQuoted ? skipIndent(from: j + 1, to: limit) : j + 1
            default:
                j += 1
            }
        }
        return nil
    }

    /// The formula from `start` to `end`, delimiters included, without what
    /// belongs to the Markdown around it: ">" at the start of further lines in
    /// a block quote, and the backslash of "\|" in a table.
    func inlineMathText(from start: Int, to end: Int) -> String {
        let line = self.line(at: start)
        var out: [UInt8] = []
        var i = start
        while i < end {
            if line.isTableRow, bytes[i] == UInt8(ascii: "\\"), bytes[i + 1] == UInt8(ascii: "|") { i += 1 }
            out.append(bytes[i])
            i += 1
            if line.isQuoted, bytes[i - 1] == Self.newline { i = skipIndent(from: i, to: end) }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private func line(at i: Int) -> Line {
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].start > i { high = mid } else { low = mid + 1 }
        }
        return lines[low - 1]
    }

    private static func isSpace(_ b: UInt8) -> Bool {
        b == 0x20 || (0x09...0x0D).contains(b)
    }

    private static func isLetterOrDigit(_ b: UInt8) -> Bool {
        (0x30...0x39).contains(b) || (0x61...0x7A).contains(b | 0x20)
    }

    /// Whether `i` is a backslash that makes the next character an ordinary
    /// one, so that it opens no region.
    func isEscape(at i: Int) -> Bool {
        let backslash = UInt8(ascii: "\\")
        guard bytes[i] == backslash, i + 1 < bytes.count else { return false }
        return [backslash, Self.backtick, Self.dollar].contains(bytes[i + 1])
    }

    // MARK: - Block structure

    /// Records fences, block starts and blank lines in one pass over the lines.
    /// This is an approximation of cmark's block parser: a mistake costs one
    /// block, not the rest of the file.
    private mutating func findBlocks() {
        var openFence: (at: Int, char: UInt8, length: Int)?
        var afterHeading = false
        var start = 0
        while start < bytes.count {
            let end = bytes[start...].firstIndex(of: Self.newline) ?? bytes.count
            defer { start = end + 1 }
            var i = skipIndent(from: start, to: end)
            lines.append(Line(start: start, isQuoted: bytes[start..<i].contains(UInt8(ascii: ">"))))

            if let fence = openFence {
                let close = runEnd(of: fence.char, from: i, to: end)
                if close - i >= fence.length, skipIndent(from: close, to: end) == end {
                    fences[fence.at] = close
                    openFence = nil
                    blockStarts.append(end + 1)
                }
                continue
            }

            if i == end {
                blankLines.append(start)
                blockStarts.append(start)
                afterHeading = false
                continue
            }

            var startsBlock = afterHeading
            while let next = listMarkerEnd(from: i, to: end) {
                startsBlock = true
                i = skipIndent(from: next, to: end)
            }
            let hashes = runEnd(of: UInt8(ascii: "#"), from: i, to: end) - i
            afterHeading = (1...6).contains(hashes) && isSpaceOrEnd(i + hashes, end)
            let isTableRow = i < end && bytes[i] == UInt8(ascii: "|")
            lines[lines.count - 1].isTableRow = isTableRow
            if afterHeading || isTableRow { startsBlock = true }

            if i < end, bytes[i] == Self.backtick || bytes[i] == UInt8(ascii: "~") {
                let char = bytes[i]
                let info = runEnd(of: char, from: i, to: end)
                // Backticks after the fence make it a code span: ```like this```
                if info - i >= 3, char != Self.backtick || !bytes[info..<end].contains(char) {
                    openFence = (i, char, info - i)
                    startsBlock = true
                }
            }
            if startsBlock { blockStarts.append(start) }
        }
        if let fence = openFence { fences[fence.at] = bytes.count }
    }

    private mutating func findBraces() {
        var open: [Int] = []
        var nextBlock = 0  // index into blockStarts
        var i = 0
        while i < bytes.count {
            while nextBlock < blockStarts.count, blockStarts[nextBlock] <= i {
                open.removeAll(keepingCapacity: true)
                nextBlock += 1
            }
            switch bytes[i] {
            case UInt8(ascii: "\\"): i += 1
            case UInt8(ascii: "{"):  open.append(i)
            case UInt8(ascii: "}"):  if let start = open.popLast() { braces[start] = i }
            default: break
            }
            i += 1
        }
    }

    /// Skips white space and block quote markers.
    private func skipIndent(from i: Int, to end: Int) -> Int {
        var i = i
        while i < end, [0x20, 0x09, 0x0D, UInt8(ascii: ">")].contains(bytes[i]) { i += 1 }
        return i
    }

    /// End of the list marker at `i`: "-", "+", "*", "1." or "1)".
    private func listMarkerEnd(from i: Int, to end: Int) -> Int? {
        guard i < end else { return nil }
        var j = i
        while j < end, j - i < 9, (0x30...0x39).contains(bytes[j]) { j += 1 }
        let marks = Array((j == i ? "-+*" : ".)").utf8)
        guard j < end, marks.contains(bytes[j]), isSpaceOrEnd(j + 1, end) else { return nil }
        return j + 1
    }

    private func isSpaceOrEnd(_ i: Int, _ end: Int) -> Bool {
        i >= end || [0x20, 0x09, 0x0D].contains(bytes[i])
    }

    private func runEnd(of char: UInt8, from i: Int, to end: Int) -> Int {
        var j = i
        while j < end, bytes[j] == char { j += 1 }
        return j
    }

    private func has(_ text: [UInt8], at i: Int) -> Bool {
        guard i + text.count <= bytes.count else { return false }
        for k in 0..<text.count where bytes[i + k] != text[k] { return false }
        return true
    }

    /// The first element greater than `i`, by binary search.
    private static func first(in sorted: [Int], after i: Int) -> Int? {
        var low = 0, high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if sorted[mid] > i { high = mid } else { low = mid + 1 }
        }
        return low < sorted.count ? sorted[low] : nil
    }
}
