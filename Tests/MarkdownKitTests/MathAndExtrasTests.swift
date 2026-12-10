import Foundation
import Testing
@testable import MarkdownKit

private func kinds(_ markdown: String) -> [BlockKind] {
    BlockStructure(text: markdown as NSString).lines.map(\.kind)
}

private func html(_ markdown: String) -> String {
    HTMLRenderer().render(markdown: markdown).trimmingCharacters(in: .whitespacesAndNewlines)
}

@Suite("Math")
struct MathTests {
    @Test("`$$` blocks hold TeX until they close; `$$ … $$` is one line of display math")
    func blocks() {
        #expect(kinds("$$\na_1 = *b*\n\n$$\nafter") == [.mathDelimiter, .mathLine, .mathLine, .mathDelimiter, .paragraph])
        #expect(kinds("$$ E = mc^2 $$") == [.mathLine])
        #expect(kinds("$$") == [.mathDelimiter])
        #expect(kinds("```\n$$\n```") == [.fenceStart(language: ""), .codeLine, .fenceEnd])
        #expect(html("$$\nx < y\n$$") == "<div class=\"math display\">\\[\nx &lt; y\n\\]</div>")
        #expect(html("$$ a+b $$") == "<div class=\"math display\">\\[\n a+b \n\\]</div>")
    }

    @Test("Inline math hugs its content and leaves prices alone")
    func inline() {
        #expect(html("so $x^2$ is") == "<p>so <span class=\"math inline\">\\(x^2\\)</span> is</p>")
        #expect(html("$$a$$ here") == "<p><span class=\"math display\">\\[a\\]</span> here</p>")
        #expect(html("costs $5 and $10") == "<p>costs $5 and $10</p>")
        #expect(html("$ x$") == "<p>$ x$</p>")
        #expect(html("$x $") == "<p>$x $</p>")
        #expect(html("$a$1") == "<p>$a$1</p>")
        // Markup inside math is TeX, not emphasis.
        #expect(html("$a*b*c$") == "<p><span class=\"math inline\">\\(a*b*c\\)</span></p>")
    }

    @Test("Double-escaped TeX punctuation control symbols normalize without breaking real line breaks")
    func normalizeDoubleEscapedPunctuation() {
        #expect(MathSource.normalize(#"100\\,\\%"#, display: false) == #"100\,\%"#)
        #expect(MathSource.normalize(#"> 0\\,\\%"#, display: false) == #"> 0\,\%"#)
        #expect(MathSource.normalize(#"\\{a, b\\}"#, display: false) == #"\{a, b\}"#)
        #expect(MathSource.normalize(#"a\\_b \\; c"#, display: false) == #"a\_b \; c"#)
        // Environments and display line breaks stay intact.
        #expect(MathSource.normalize(#"\begin{pmatrix} 1 \\ 2 \end{pmatrix}"#, display: false) == #"\begin{pmatrix} 1 \\ 2 \end{pmatrix}"#)
        #expect(MathSource.normalize(#"a = 1 \\ b = 2"#, display: true) == #"a = 1 \\ b = 2"#)
        #expect(MathSource.normalize(#"a = 1 \\[5pt] b = 2"#, display: true) == #"a = 1 \\[5pt] b = 2"#)
        #expect(MathSource.normalize(#"a = 1 \\* b = 2"#, display: true) == #"a = 1 \\* b = 2"#)
        #expect(MathSource.normalize("a \\\\% comment\nb", display: true) == "a \\\\% comment\nb")
        #expect(MathSource.normalize("100\\\\,\\\\%", display: true) == #"100\,\%"#)
        #expect(html(#"objectif : $100\\,\\%$"#) == #"<p>objectif : <span class="math inline">\(100\,\%\)</span></p>"#)
    }

    @Test("Pages load KaTeX and Mermaid only when they need them")
    func headScripts() {
        let renderer = HTMLRenderer()
        #expect(!renderer.renderDocument(markdown: "plain", title: "t", css: "").contains("katex"))
        #expect(renderer.renderDocument(markdown: "$x$", title: "t", css: "").contains("katex@0.19.0"))
        let mermaid = renderer.renderDocument(markdown: "```mermaid\ngraph TD; A-->B\n```", title: "t", css: "")
        #expect(mermaid.contains("<pre class=\"mermaid\">graph TD; A--&gt;B\n</pre>"))
        #expect(mermaid.contains("mermaid@11.17.2"))
        #expect(!mermaid.contains("katex"))
    }
}

@Suite("Superscript, subscript and emoji")
struct ExtrasTests {
    @Test("^Super^ and ~sub~ take single words; ~spaced words~ still strike through")
    func scripts() {
        #expect(html("x^2^ and H~2~O") == "<p>x<sup>2</sup> and H<sub>2</sub>O</p>")
        #expect(html("~struck out~") == "<p><del>struck out</del></p>")
        #expect(html("~~both~~") == "<p><del>both</del></p>")
        #expect(html("a ^ b ^ c") == "<p>a ^ b ^ c</p>")
        // A footnote's caret is not a superscript.
        #expect(html("x[^1]\n\n[^1]: note").contains("footnote-ref"))
    }

    @Test(":shortcodes: become emoji; unknown names and times stay text")
    func emoji() {
        #expect(html("Ship it :rocket: :+1:") == "<p>Ship it <span class=\"emoji\" title=\":rocket:\">🚀</span> <span class=\"emoji\" title=\":+1:\">👍</span></p>")
        #expect(html(":not_an_emoji:") == "<p>:not_an_emoji:</p>")
        #expect(html("at 10:30:00") == "<p>at 10:30:00</p>")
        #expect(html("a:smile:") == "<p>a:smile:</p>")
        let headings = BlockStructure(text: "# Done :tada:" as NSString).headings(in: "# Done :tada:" as NSString)
        #expect(headings.first?.title == "Done 🎉")
    }
}

@Suite("Term and definition lists")
struct DefinitionListTests {
    @Test("A term followed by `: ` lines is a definition list")
    func parse() {
        let list = DefinitionList(lines: ["Term", ": one", ": two", "Other", ":\tthree"])
        #expect(list?.items == [
            .init(term: "Term", definitions: ["one", "two"]),
            .init(term: "Other", definitions: ["three"]),
        ])
        #expect(DefinitionList(lines: [": no term"]) == nil)
        #expect(DefinitionList(lines: ["Term", "Another term", ": def"]) == nil)
        #expect(DefinitionList(lines: ["Term", ": def", "Dangling"]) == nil)
        #expect(DefinitionList(lines: ["Ratio", ":3 is not one"]) == nil)
    }

    @Test("Export writes `<dl>`, unless the extension is off")
    func export() {
        #expect(html("Term *one*\n: The **first**.") == "<dl>\n<dt>Term <em>one</em></dt>\n<dd>The <strong>first</strong>.</dd>\n</dl>")
        #expect(html("Just a paragraph\nwith two lines") == "<p>Just a paragraph\nwith two lines</p>")
        var extensions = SyntaxExtensions.all
        extensions.remove(.definitionLists)
        let plain = HTMLRenderer(extensions: extensions).render(markdown: "Term\n: def")
        #expect(plain.trimmingCharacters(in: .whitespacesAndNewlines) == "<p>Term\n: def</p>")
    }
}
