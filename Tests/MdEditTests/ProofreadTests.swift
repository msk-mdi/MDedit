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
    }

    @Test("Lines end as they did, so line breaks are neither added nor lost")
    func lineEnds() {
        #expect(Proofreader.keepingLineEnds(of: "a  \nb\nc", in: "A\nB  \nC") == "A  \nB\nC")
        #expect(Proofreader.keepingLineEnds(of: "a\nb", in: "A  ") == "A  ")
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
