import Testing
import Foundation
@testable import MarkViewCore

// The marks of the comparison view, on pages as MarkdownRenderer makes them.

/// Renders both and marks the differences. In the result "[-...-]" and
/// "{+...+}" stand for the elements around text, for legible tests.
private func compare(_ left: String, _ right: String, _ type: MarkdownDocument.FileType = .markdown,
                     rightType: MarkdownDocument.FileType? = nil, math: Bool = true) -> (left: String, right: String) {
    let marked = DiffAnnotator.compare(
        left: MarkdownRenderer.render(text: left, fileType: type, math: math),
        right: MarkdownRenderer.render(text: right, fileType: rightType ?? type, math: math),
        comparingFormat: type == rightType ?? type, math: math)
    return (short(marked.left), short(marked.right))
}

private func short(_ html: String) -> String {
    html.replacing("<del class=\"diff-removed\">", with: "[-").replacing("</del>", with: "-]")
        .replacing("<ins class=\"diff-added\">", with: "{+").replacing("</ins>", with: "+}")
        .trimmingCharacters(in: .newlines)
}

@Suite("Comparison: marks")
struct DiffMarkTests {

    @Test("Changed words are marked, words in a row together")
    func words() {
        let (l, r) = compare("the quick brown fox jumps", "the very slow brown fox runs")
        #expect(l == "<p>the [-quick-] brown fox [-jumps-]</p>")
        #expect(r == "<p>the {+very slow+} brown fox {+runs+}</p>")
    }

    @Test("Pages that are the same are left alone")
    func same() {
        let page = MarkdownRenderer.renderMarkdown("# T\n\n*b* $E$ `c`\n\n```\nx\n```\n\n| a |\n|---|\n| b |\n\n- [ ] t\n\n[l](u) ![i](i.png)[^1]\n\n[^1]: note")
        let marked = DiffAnnotator.compare(left: page, right: page)
        #expect(marked.left == page)
        #expect(marked.right == page)
        #expect(!marked.hasMarks)
    }

    @Test("Everything keeps its formatting", arguments: [
        ("# Old title", "# New title", "<h1>[-Old-] title</h1>", "<h1>{+New+} title</h1>"),
        ("- a\n- b", "- a\n- c", "<li>[-b-]</li>", "<li>{+c+}</li>"),
        ("1. a\n2. b", "1. a\n2. b\n3. c", "<li>b</li>", "<li>{+c+}</li>"),
        ("> a", "> b", "<blockquote>\n<p>[-a-]</p>", "<blockquote>\n<p>{+b+}</p>"),
        ("| a | b |\n|---|--:|\n| 1 | 2 |", "| a | b |\n|---|--:|\n| 1 | 3 |",
         "<td align=\"right\">[-2-]</td>", "<td align=\"right\">{+3+}</td>"),
        ("a **b c** d", "a **b x** d", "<strong>b [-c-]</strong> d", "<strong>b {+x+}</strong> d"),
        ("[one](/u)", "[two](/u)", "<a href=\"/u\">[-one-]</a>", "<a href=\"/u\">{+two+}</a>"),
        ("use `foo()`.", "use `bar()`.", "<code>[-foo()-]</code>.", "<code>{+bar()+}</code>."),
        ("<details><summary>a</summary>b</details>", "<details><summary>a</summary>c</details>",
         "<summary>a</summary>[-b-]</details>", "<summary>a</summary>{+c+}</details>"),
    ])
    func formatting(left: String, right: String, wantLeft: String, wantRight: String) {
        let (l, r) = compare(left, right)
        #expect(l.contains(wantLeft), "\(l)")
        #expect(r.contains(wantRight), "\(r)")
    }

    @Test("A change of looks only is marked", arguments: [
        ("a b", "a **b**", "<p>a [-b-]</p>", "<p>a <strong>{+b+}</strong></p>"),
        ("# a", "## a", "<h1>[-a-]</h1>", "<h2>{+a+}</h2>"),
        ("- a", "1. a", "<li>[-a-]</li>", "<li>{+a+}</li>"),
        ("[a](/x)", "[a](/y)", "<a href=\"/x\">[-a-]</a>", "<a href=\"/y\">{+a+}</a>"),
    ])
    func looks(left: String, right: String, wantLeft: String, wantRight: String) {
        let (l, r) = compare(left, right)
        #expect(l.contains(wantLeft), "\(l)")
        #expect(r.contains(wantRight), "\(r)")
    }

    @Test("What looks the same is not marked", arguments: [
        ("a b\nc", "a\nb c"), ("*a*", "_a_"), ("- a\n- b", "* a\n* b"), ("- a\n- b", "- a\n\n- b"),
        ("Title\n=====", "# Title"), ("| a |\n|---|", "| a     |\n|-------|"),
        ("a\n\n\nb", "a\n\nb"), ("a\r\nb\r\n", "a\nb\n"),
    ])
    func noVisibleDifference(left: String, right: String) {
        let marked = DiffAnnotator.compare(left: MarkdownRenderer.renderMarkdown(left),
                                           right: MarkdownRenderer.renderMarkdown(right))
        #expect(!marked.hasMarks, "\(marked)")
    }

    @Test("Images, checkboxes and rules are marked themselves")
    func elements() {
        let (l, r) = compare("![x](a.png)\n\n- [ ] t", "![x](b.png)\n\n- [x] t\n\n---")
        #expect(l.contains("<img class=\"diff-removed\" src=\"a.png\""))
        #expect(r.contains("<img class=\"diff-added\" src=\"b.png\""))
        #expect(l.contains("<input class=\"diff-removed\" type=\"checkbox\" disabled> t"))
        #expect(r.contains("<input class=\"diff-added\" type=\"checkbox\" disabled checked> t"))
        #expect(r.contains("<hr class=\"diff-added\""))
    }

    @Test("Formulas are marked as a whole, and stay what they are")
    func formulas() {
        let (l, r) = compare("so $\\sqrt{a b}$ x\n\n$$\na \\\\ b\n$$", "so $\\sqrt{a c}$ x\n\n$$\na \\\\ c\n$$")
        #expect(l.contains("so <span class=\"math-inline diff-removed\">$\\sqrt{a b}$</span> x"))
        #expect(r.contains("so <span class=\"math-inline diff-added\">$\\sqrt{a c}$</span> x"))
        #expect(l.contains("<div class=\"math-display diff-removed\">$$\na \\\\ b\n$$</div>"))
        #expect(r.contains("<div class=\"math-display diff-added\">$$\na \\\\ c\n$$</div>"))
        #expect(!compare("$x$ a", "$x$ b").left.contains("math-inline diff"))
    }

    @Test("The other kind of formula stays in one piece")
    func texDelimiters() {
        #expect(compare("so \\\\( a + b \\\\).", "so \\\\( a + c \\\\).").left == "<p>so [-\\( a + b \\).-]</p>")
        #expect(compare("\\\\( a + b \\\\)", "\\\\( a + c \\\\)", math: false).left == "<p>\\( a + [-b-] \\)</p>")
    }

    @Test("With math off dollar signs are ordinary text")
    func mathOff() {
        #expect(compare("$a b$", "$a c$", math: false).left == "<p>$a [-b$-]</p>")
    }

    @Test("Of a code block only what changed is marked, and its indentation counts")
    func code() {
        let (l, r) = compare("```go\nif x {\n\ta()\n\tb()\n}\n```", "```go\nif y {\n\ta()\n\t\tb()\n}\n```")
        #expect(l.contains("<code class=\"language-go\">if [-x-] {\n\ta()\n[-\tb()-]\n}\n</code>"), "\(l)")
        #expect(r.contains("<code class=\"language-go\">if {+y+} {\n\ta()\n{+\t\tb()+}\n}\n</code>"), "\(r)")
    }

    @Test("A footnote more does not mark the way back from those after it")
    func footnotes() {
        let (l, r) = compare("b[^b]\n\n[^b]: note", "a[^a] b[^b]\n\n[^a]: new\n[^b]: note")
        #expect(!l.contains("↩-]") && !r.contains("{+↩"), "\(r)")
        #expect(r.contains("{+new+}") && !r.contains("{+note"))
    }

    @Test("A paragraph more marks nothing else")
    func inserted() {
        let (l, r) = compare("one a\n\nthree a", "one a\n\ntwo a\n\nthree a")
        #expect(!l.contains("[-"))
        #expect(r == "<p>one a</p>\n<p>{+two a+}</p>\n<p>three a</p>")
    }

    @Test("Of two ways to mark an insertion, the one that marks whole blocks is taken")
    func blockStarts() {
        let (l, r) = compare("- x\n- a task", "- x\n- a point more\n- a task done")
        #expect(!l.contains("[-"))
        #expect(r.contains("<li>{+a point more+}</li>\n<li>a task {+done+}</li>"), "\(r)")
    }
}

@Suite("Comparison: text files")
struct DiffTextFileTests {

    @Test("Text is marked, and no tag shown")
    func text() {
        let (l, r) = compare("a <b>\n  c\n", "a <x>\n    c\n", .plainText)
        #expect(l == "<pre class=\"plain-text\">a [-&lt;b&gt;\n  c-]\n</pre>")
        #expect(r == "<pre class=\"plain-text\">a {+&lt;x&gt;\n    c+}\n</pre>")
    }

    @Test("Lines broken elsewhere are not a change")
    func reflowed() {
        #expect(!compare("a b\nc d", "a\nb c d", .plainText).left.contains("[-"))
    }

    @Test("Beside a Markdown document only the text counts")
    func mixed() {
        let (l, r) = compare("**Same** text\n\n    code", "Same words\n\n  code", .markdown, rightType: .plainText)
        #expect(l.contains("<p><strong>Same</strong> [-text-]</p>") && !l.contains("[-code"), "\(l)")
        #expect(r.contains("Same {+words+}\n\n  code"), "\(r)")
    }
}

@Suite("Comparison: images and links of each side")
struct DiffSideTests {
    let there = URL(fileURLWithPath: "/there/docs", isDirectory: true)

    @Test("Images of the second file say so")
    func images() {
        let body = "<img class=\"diff-added\" src=\"i/a b.png\" alt=\"\"><img src=\"https://x/y.png\">"
        let out = LocalImageRewriter.rewriteLocalImageSources(in: body, baseDir: there, document: .compared)
        #expect(out == "<img class=\"diff-added\" src=\"mvimg://compared/there/docs/i/a%20b.png\" alt=\"\"><img src=\"https://x/y.png\">")
        #expect(LocalImageRewriter.rewriteLocalImageSources(in: "<img src=\"a.png\">", baseDir: there)
            == "<img src=\"mvimg://localhost/there/docs/a.png\">")
    }

    @Test("Relative links lead to files beside the second file", arguments: [
        ("other.md", "file:///there/docs/other.md"), ("../up.md#part", "file:///there/docs/../up.md#part"),
        ("#part", "#part"), ("https://x/y", "https://x/y"), ("mailto:a@b", "mailto:a@b"), ("//host/x", "file://host/x"),
    ])
    func links(href: String, want: String) throws {
        let out = LocalImageRewriter.rewriteRelativeLinks(in: "<a class=\"c\" href=\"\(href)\">x</a>", baseDir: there)
        let got = try #require(out.firstMatch(of: /href="([^"]*)"/)?.1)
        #expect(URL(string: String(got))?.standardized == URL(string: want)?.standardized, "\(out)")
    }
}

@Suite("Comparison: large and hostile input")
struct DiffRobustnessTests {

    @Test("Matching is the longest common subsequence")
    func longest() {
        #expect(DiffAnnotator.matches([1, 2, 3], [1, 2, 3]).map(\.0) == [0, 1, 2])
        #expect(DiffAnnotator.matches([1, 2], [3, 4]).isEmpty)
        #expect(DiffAnnotator.matches([], [1]).isEmpty)
        let some = DiffAnnotator.matches([8, 1, 2, 3, 4, 9], [8, 2, 5, 4, 1, 9])
        #expect(some.map(\.0) == [0, 2, 4, 5])
        #expect(some.map(\.1) == [0, 1, 3, 5])
    }

    @Test("Matches ascend and are of equal elements, also in large inputs")
    func consistent() {
        var random = SystemRandomNumberGenerator()
        for (size, kinds) in [(12, 4), (300, 40), (5000, 9), (5000, 4000)] {
            let a = (0..<size).map { _ in Int.random(in: 0..<kinds, using: &random) }
            let b = (0..<size).map { _ in Int.random(in: 0..<kinds, using: &random) }
            let pairs = DiffAnnotator.matches(a, b)
            #expect(pairs.allSatisfy { a[$0.0] == b[$0.1] })
            #expect(zip(pairs, pairs.dropFirst()).allSatisfy { $0.0 < $1.0 && $0.1 < $1.1 })
        }
    }

    @Test("Changes at both ends of a long document do not mark all between them")
    func bothEnds() {
        let middle = (0..<3000).map { "word\($0) and the" }
        for separator in [" ", "\n\n"] {
            let (l, r) = compare((["first"] + middle + ["last"]).joined(separator: separator),
                                 (["1st"] + middle + ["end"]).joined(separator: separator))
            #expect(l.components(separatedBy: "[-").count == 3)
            #expect(l.contains("[-first-]") && l.contains("[-last-]"))
            #expect(r.contains("{+1st+}") && r.contains("{+end+}"))
        }
    }

    @Test("Marks never break a tag, nor add anything but marks", arguments: [
        "a < b > c & d", "<a title=\"x > y\" href=\"/\">z</a>", "<b>unclosed <i>x", "</p></div></div> stray", "<div><details>open",
        "\\\\( \\\\( \\\\[ x", "<!-- c --> x <!-- open", "<span class=\"math-inline\">x <b>y</b></span>",
        "<pre>\n  a\n</pre>", "<", "x <", "<a", "<a href=\"", "</", "é e\u{301} \u{0}", "",
    ])
    func hostile(source: String) {
        for unsafe in [false, true] {
            let page = MarkdownRenderer.renderMarkdown(source, allowUnsafeHTML: unsafe)
            let marked = DiffAnnotator.compare(left: page, right: "<p>other</p>")
            let without = marked.left.replacing(/<del class="diff-removed">|<\/del>| class="diff-removed"| diff-removed/, with: "")
            #expect(without == page)
        }
    }

    @Test("A document cannot mark differences itself")
    func forged() {
        let out = MarkdownRenderer.renderMarkdown("<ins class=\"diff-added\">a</ins> <span class=\"x diff-added\">b</span>\n\n<div class=\"diff-removed\">c</div>")
        #expect(!out.contains("diff-"))
        #expect(out.contains("<span class=\"x\">"))
    }

    @Test("Takes no longer than reading the page would", arguments: [
        "a ", "<b>a ", "<ul><li>a", "\\( ", "\\[ a", "</li>", "<span class=\"math-inline\">", "<pre>\n ", "a\n\n", "<", "<!--", "<a \"",
    ])
    func linear(unit: String) {
        let n = 300_000 / unit.utf8.count
        let page = String(repeating: unit, count: n)
        let other = String(repeating: "b " + unit, count: n / 2)
        let took = ContinuousClock().measure { _ = DiffAnnotator.compare(left: page, right: other) }
        #expect(took < .seconds(15), "\(took)")
    }

    @Test("Lines that differ are counted, whatever ends them")
    func lines() {
        #expect(DiffAnnotator.changedLines(left: "same\nold\nsame2", right: "same\nnew\nextra\nsame2") == (1, 2))
        #expect(DiffAnnotator.changedLines(left: "a\r\nb\r\nc", right: "a\nb\nd") == (1, 1))
        #expect(DiffAnnotator.changedLines(left: "a\n", right: "a\n") == (0, 0))
    }
}
