import Foundation
import Testing
@testable import MarkViewCore

@Suite("What is a formula")
struct MathTests {

    /// The formulas marked in the page, as HTML.
    private func formulas(_ source: String, math: Bool = true) -> [String] {
        MarkdownRenderer.renderMarkdown(source, math: math)
            .matches(of: /<span class="math-inline">(.*?)<\/span>/.dotMatchesNewlines()).map { String($0.1) }
    }

    @Test("Formulas", arguments: [
        ("$x + 1$", ["$x + 1$"]),
        ("so $a$, ($b$) and $c$.", ["$a$", "$b$", "$c$"]),
        ("costs $5 for $x$", ["$x$"]),
        ("$\\$5$", ["$\\$5$"]),
        ("$\\text{if $x$}$", ["$\\text{if $x$}$"]),
        ("**$a*b*c$**", ["$a*b*c$"]),
        ("$x_{1}$ and _$y_{2}$_", ["$x_{1}$", "$y_{2}$"]),
        ("$a \\\\ b$", ["$a \\\\ b$"]),
        ("$a < b$ $c \\& d$ $e &lt; f$", ["$a &lt; b$", "$c \\&amp; d$", "$e &lt; f$"]),
        ("$a +\nb$", ["$a +\nb$"]),
        ("$a\n=\nb$", ["$a\n=\nb$"]),
        ("> $a\n> = b$", ["$a\n= b$"]),
        ("$a\n> b$", ["$a\n&gt; b$"]),
        ("$|x|$", ["$|x|$"]),
        ("| a |\n|---|\n| $\\|x\\|$ |", ["$|x|$"]),
        ("# $x$\n\n- $y$", ["$x$", "$y$"]),
        ("<div>\n$x$\n</div>", ["$x$"]),
    ])
    func found(source: String, expected: [String]) {
        #expect(formulas(source) == expected)
    }

    @Test("Not formulas", arguments: [
        "costs $5 and then $10 more", "set $HOME and $PATH first", "the $ flag; $ no longer",
        "$5-$10", "$HOME/$USER", "\\$x + 1\\$", "`$x + 1$`", "    $x + 1$ or so", "$x", "$ x$", "$x $",
        "${HOME} and ${PATH}", "$x}$ {y$", "a $x\n\ny$ b", "- a $x\n- y$ b",
        "| a | b |\n|---|---|\n| $|x$ | y |",
        "<del class=\"diff-removed\">a$</del> <del class=\"diff-removed\">b$</del>",
    ])
    func notFound(source: String) {
        let out = MarkdownRenderer.renderMarkdown(source)
        // An indented code block is marked, but the page leaves code alone.
        if source.hasPrefix("    ") {
            #expect(out.contains("<pre><code><span"))
        } else {
            #expect(!out.contains("math-"), "\(out)")
            #expect(!out.contains("mvmath"))
        }
        #expect(!source.contains("$") || out.contains("$"))
    }

    @Test("An escaped dollar sign is shown without its backslash")
    func escaped() {
        #expect(MarkdownRenderer.renderMarkdown("\\$x + 1\\$").contains("<p>$x + 1$</p>"))
    }

    @Test("With math off dollar signs are ordinary text")
    func off() {
        let out = MarkdownRenderer.renderMarkdown("$a *b* c$\n\n$$\nx\n$$", math: false)
        #expect(out.contains("$a <em>b</em> c$"))
        #expect(!out.contains("math-"))
        let (left, _) = DiffAnnotator.diffedMarkdownSourcesWordByWord(leftText: "$x$", rightText: "$y$", math: false)
        #expect(!left.contains("color"))
    }

    @Test("A formula in an attribute stays one", arguments: [
        "[a](/u \"$x\\\" onclick=y$\")", "<a title=\"$ onclick=x $x onclick=alert(1) $\" href=\"/\">a</a>",
        "<a title='$x\" onclick=\"y$'>a</a>", "<img alt=\"$x$\" src=\"a.png\">", "[a](<$x y$>)",
        "<a <script></script>title=\"$x$\">", "<div title=\"$x>y$\">",
    ])
    func attributes(source: String) {
        let out = MarkdownRenderer.renderMarkdown(source)
        #expect(!out.contains("mvmath"))
        for tag in out.matches(of: /<[^>]*>/) {
            let names = String(tag.0).replacing(/"[^"]*"/, with: "")
            #expect(!names.contains("onclick"), "\(out)")
            #expect(!names.contains("math-inline") , "\(out)")
        }
    }

    @Test("Links whose label is a formula still work")
    func references() {
        #expect(MarkdownRenderer.renderMarkdown("[$x$]\n\n[$x$]: /there").contains("href=\"/there\""))
    }

    @Test("Takes linear time", arguments: [
        "$a ", "$a$ ", "${", "${}", "$x{$x{}", "$", "{", "}", "$a\n", "> $a\n", "| $a ", "$\\", " ", "$a|",
    ])
    func linear(unit: String) {
        let n = 200_000 / unit.utf8.count
        let sources = [String(repeating: unit, count: n), String(repeating: "${", count: 60_000)
            + String(repeating: "}", count: 60_000) + String(repeating: unit, count: n / 2)]
        let took = ContinuousClock().measure { for s in sources { _ = DiffAnnotator.atomize(s) } }
        #expect(took < .seconds(5), "\(took)")
    }
}
