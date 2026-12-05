import AppKit
import Testing
@testable import MdEdit

@MainActor
@Suite("Proofread")
struct ProofreadTests {
    private func makeEditor(_ text: String) -> (Document, EditorViewController, NSWindow) {
        let document = Document(text: text, theme: .light)
        let editor = EditorViewController(textStorage: document.storage)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = editor.view
        return (document, editor, window)
    }

    @Test("The same text has no changes")
    func noChanges() {
        #expect(Proofreader.diff("Hello there.", "Hello there.") == [.init(kind: .same, text: "Hello there.")])
    }

    @Test("A corrected word reads as the old one struck out, then the new")
    func changedWord() {
        let segments = Proofreader.diff("Ths is **realy** nice.", "This is **really** nice.")
        #expect(segments == [
            .init(kind: .removed, text: "Ths"), .init(kind: .inserted, text: "This"),
            .init(kind: .same, text: " is **"),
            .init(kind: .removed, text: "realy"), .init(kind: .inserted, text: "really"),
            .init(kind: .same, text: "** nice."),
        ])
    }

    @Test("Added and dropped punctuation show on their own")
    func punctuation() {
        let segments = Proofreader.diff("Yes I can", "Yes, I can.")
        #expect(segments.filter { $0.kind == .inserted }.map(\.text) == [",", "."])
        #expect(!segments.contains { $0.kind == .removed })
        #expect(Proofreader.tokens("don't stop") == ["don't", " ", "stop"])
    }

    @Test("What the model wraps around its answer is taken off")
    func cleaning() {
        #expect(Proofreader.cleaned("Here is the corrected text:\n\nHello world.", original: "Helo world.") == "Hello world.")
        #expect(Proofreader.cleaned("```\nHello world.\n```", original: "Helo world.") == "Hello world.")
        #expect(Proofreader.cleaned("<text>\nHello world.\n</text>", original: "Helo world.") == "Hello world.")
        #expect(Proofreader.cleaned("\"Hello world.\"", original: "Helo world.") == "Hello world.")
        // The selection's own surrounding whitespace stays.
        #expect(Proofreader.cleaned("Hello world.", original: "  Helo world.\n") == "  Hello world.\n")
        // A code block the user selected is not a fence to remove.
        #expect(Proofreader.cleaned("```\ncode\n```", original: "```\ncode\n```") == "```\ncode\n```")
        #expect(Proofreader.cleaned("  ", original: "Text") == "Text")
    }

    @Test("Code and URLs are hidden from the model and put back")
    func protection() {
        let text = "Use `consol.log`, see [docs](https://exmple.com/a \"T\") or <https://b.c> and https://d.e/f."
        let (masked, kept) = Proofreader.protected(text)
        #expect(masked == "Use ⟦1⟧, see [docs](⟦2⟧) or ⟦3⟧ and ⟦4⟧.")
        #expect(kept == ["`consol.log`", "https://exmple.com/a \"T\"", "<https://b.c>", "https://d.e/f"])
        #expect(Proofreader.restored(masked, kept) == text)
        #expect(Proofreader.restored("Use ⟦1⟧, see [docs] or ⟦3⟧ and ⟦4⟧.", kept) == nil)
        #expect(Proofreader.restored(masked + " ⟦1⟧", kept) == nil)
        // A marker the model rewrote is still found, unless the text had that form already.
        #expect(Proofreader.restored("Use [1] here.", ["`x`"], masked: "Use ⟦1⟧ here.") == "Use `x` here.")
        #expect(Proofreader.restored("See [1] and [1].", ["`x`"], masked: "See [1] and ⟦1⟧.") == nil)
        // What is put back is never taken for a marker itself.
        #expect(Proofreader.restored("⟦1⟧ ⟦2⟧", ["[2]", "`y`"], masked: "⟦1⟧ ⟦2⟧") == "[2] `y`")
    }

    @Test("Lines end as they did, so line breaks are neither added nor lost")
    func lineEnds() {
        #expect(Proofreader.keepingLineEnds(of: "a  \nb\nc", in: "A\nB  \nC") == "A  \nB\nC")
        #expect(Proofreader.keepingLineEnds(of: "a\nb", in: "A  ") == "A  ")
    }

    @Test("A selection is cut at paragraphs, code kept out, and joins back as it was")
    func pieces() {
        let text = "One para.\nStill one.\n\nTwo para.\n\n```swift\nlet x = 1\n```\n\nThree."
        let pieces = Proofreader.pieces(of: text, limit: 25)
        #expect(pieces.map(\.text).joined() == text)
        #expect(pieces == [
            .init(text: "One para.\nStill one.\n\n", proofread: true),
            .init(text: "Two para.\n\n", proofread: true),
            .init(text: "```swift\nlet x = 1\n```\n\n", proofread: false),
            .init(text: "Three.", proofread: true),
        ])
        // Under the limit, paragraphs go together.
        #expect(Proofreader.pieces(of: "A.\n\nB.\n", limit: 100) == [.init(text: "A.\n\nB.\n", proofread: true)])
        // Front matter, only at the top of the document.
        let front = "---\ntitle: Helo\n---\nBody txt."
        #expect(Proofreader.pieces(of: front, startsDocument: true).first == .init(text: "---\ntitle: Helo\n---\n", proofread: false))
        #expect(Proofreader.pieces(of: front).first?.proofread == true)
        // Lines the editor knows are code, though no fence is selected.
        #expect(Proofreader.pieces(of: "let x = 1\n```\nProse.", keptLines: [0, 1]) == [
            .init(text: "let x = 1\n```\n", proofread: false), .init(text: "Prose.", proofread: true),
        ])
    }

    @Test("A paragraph over the limit is cut at lines, then at sentences")
    func longParagraph() {
        let sentence = "This is a sentence of prose. "
        let line = String(repeating: sentence, count: 10)
        let text = line + "\n" + line
        let pieces = Proofreader.pieces(of: text, limit: 100)
        #expect(pieces.map(\.text).joined() == text)
        #expect(pieces.count > 2)
        #expect(pieces.allSatisfy { $0.text.count <= 100 })
        #expect(pieces.filter(\.proofread).count == 8)
    }

    @MainActor final class Steps { var done: [Int] = [] }

    @Test("Each piece is corrected in turn; one that fails stays as it was")
    func chunked() async throws {
        struct Refused: Error {}
        let text = "aa\n\n```\naa\n```\n\nbb\n\ncc"
        let steps = Steps()
        let outcome = try await Proofreader.proofread(text, progress: { done, _ in steps.done.append(done) }, correct: { piece in
            if piece.hasPrefix("bb") { throw Refused() }
            return piece.uppercased()
        })
        // The code is not sent; the piece refused is kept as it was.
        #expect(outcome.text == "AA\n\n```\naa\n```\n\nbb\n\ncc")
        #expect(steps.done == [0, 1, 2])
        #expect(outcome.skipped.count == 1)

        // When every piece fails, that is the error.
        await #expect(throws: Refused.self) {
            _ = try await Proofreader.proofread("bb", correct: { _ in throw Refused() })
        }
    }

    @Test("Proofread is offered for a selection of prose only")
    func offered() {
        let (_, editor, _) = makeEditor("Some prose.\n\n```\ncode\n```\n")
        let textView = editor.textView
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(!textView.canProofreadSelection)
        textView.setSelectedRange(NSRange(location: 0, length: 4))
        #expect(textView.canProofreadSelection)
        textView.setSelectedRange(NSRange(location: 17, length: 4))
        #expect(!textView.canProofreadSelection)
    }

    @Test("The context menu starts with Proofread when there is a selection")
    func contextMenu() throws {
        let (_, editor, window) = makeEditor("Some prose.")
        let textView = editor.textView
        textView.setSelectedRange(NSRange(location: 0, length: 4))
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: NSPoint(x: 20, y: 280), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(textView.menu(for: event))
        #expect(menu.items.first?.action == #selector(MarkdownTextView.proofreadSelection(_:)))
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        let plain = textView.menu(for: event)
        #expect(plain?.items.first?.action != #selector(MarkdownTextView.proofreadSelection(_:)))
    }

    @Test("Replacing is one undo step, and refused once the text has changed")
    func apply() throws {
        let (document, editor, _) = makeEditor("Ths is nice. End")
        let textView = editor.textView
        let range = NSRange(location: 0, length: 12)
        #expect(textView.applyProofread("This is nice.", to: range, original: "Ths is nice."))
        #expect(document.text == "This is nice. End")
        #expect(textView.selectedRange() == NSRange(location: 0, length: 13))
        try #require(textView.undoManager).undo()
        #expect(document.text == "Ths is nice. End")

        textView.insertText("X", replacementRange: NSRange(location: 0, length: 0))
        #expect(!textView.applyProofread("This is nice.", to: range, original: "Ths is nice."))
        #expect(document.text == "XThs is nice. End")
    }
}
