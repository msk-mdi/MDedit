import AppKit
import MarkdownKit

/// The editor's text view: adds clickable task boxes and Command-click links
/// on top of `NSTextView`'s own mouse handling.
final class MarkdownTextView: NSTextView {
    /// Asked to follow a link's destination exactly as written in the markdown.
    var onOpenLink: ((String) -> Void)?
    /// Whether single-clicking a link opens it (locked Read mode) rather than ⌘-click.
    var singleClickLinks = false
    /// Told which character index the pointer is over, or nil in empty space.
    var onHoverCharacter: ((Int?, NSPoint) -> Void)?
    /// The document's file, for placing and linking pasted images.
    var documentURL: () -> URL? = { nil }
    /// Asked to open markdown files dropped onto the text.
    var onOpenFiles: (([URL]) -> Void)?
    /// Told when the text stops taking the keyboard, or leaves its window,
    /// as when another tab is chosen.
    var onLoseFocus: (() -> Void)?

    /// Insertion points besides the selection, for typing in several places.
    /// Kept in order, so drawing can find the ones on screen.
    var additionalCarets: [Int] = [] {
        didSet {
            guard additionalCarets != oldValue else { return }
            if zip(additionalCarets, additionalCarets.dropFirst()).contains(where: >) { additionalCarets.sort() }
            needsDisplay = true
        }
    }
    /// Set while an edit at several places runs, so the selection it leaves
    /// behind does not clear the extra carets, and the delegate stays out.
    private(set) var isEditingAtCarets = false

    func setEditingAtCarets(_ editing: Bool) {
        isEditingAtCarets = editing
    }

    /// Set while a command replaces text, so the delegate does not take a
    /// one-character replacement for a typed delimiter.
    fileprivate(set) var isReplacingAsCommand = false

    /// Set while an input method shows text it is still composing, as a
    /// dead key or an IME does: that is not typing a delimiter either.
    private(set) var isSettingMarkedText = false

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        isSettingMarkedText = true
        defer { isSettingMarkedText = false }
        keepingCarets(after: replacementRange.location != NSNotFound ? replacementRange.location
                      : hasMarkedText() ? markedRange().location : self.selectedRange().location) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        }
        markComposition()
    }

    override func unmarkText() {
        super.unmarkText()
        markComposition()
    }

    /// Tells the storage what is being composed, so restyling keeps its look.
    func markComposition() {
        (textStorage as? MarkdownTextStorage)?.markComposing(hasMarkedText() ? markedRange() : nil, attributes: markedTextAttributes ?? [:])
    }

    /// Where the text starts is the inset, always. A document opening with
    /// a code card has its first line moved down for the card's padding
    /// (`TableTypesetter`), and AppKit took the origin up by as much, but
    /// only now and then: as the front matter's `---` hid and showed, the
    /// text, its code backgrounds and the caret were each placed from a
    /// different origin, up to the padding apart.
    override var textContainerOrigin: NSPoint {
        NSPoint(x: textContainerInset.width, y: textContainerInset.height)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onLoseFocus?() }
        return resigned
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { onLoseFocus?() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        if !isEditingAtCarets, !additionalCarets.isEmpty { additionalCarets = [] }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    }

    // MARK: - Proofread

    /// The proofread whose popover is showing, if any.
    var proofreadSession: ProofreadSession?

    /// Proofread comes first in the menu of a selection of prose.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard let menu, canProofreadSelection else { return menu }
        let item = NSMenuItem(title: String(localized: "Proofread"), action: #selector(proofreadSelection(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "text.badge.checkmark", accessibilityDescription: nil)
        item.toolTip = Proofreader.unavailableReason
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(item, at: 0)
        return menu
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(proofreadSelection(_:)) {
            return canProofreadSelection && Proofreader.unavailableReason == nil
        }
        return super.validateMenuItem(item)
    }

    // MARK: - Accessibility

    /// VoiceOver reads what is drawn: no hidden `**` or `#`, bullets as
    /// bullets, ticked boxes as "checked".
    override func accessibilityString(for range: NSRange) -> String? {
        guard let textStorage else { return super.accessibilityString(for: range) }
        return SpokenText.string(of: textStorage, in: range)
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        guard let textStorage else { return super.accessibilityAttributedString(for: range) }
        return SpokenText.attributedString(of: textStorage, in: range)
    }

    // MARK: - Wrapping table rows

    /// In a table whose cells wrap, ↑ on a cell's first line and ↓ on its
    /// last leave the row. TextKit looks for the line just above or below,
    /// which is still inside the row, and would find the same cell again.
    override func moveDown(_ sender: Any?) {
        if !leaveWrappingRow(down: true, extending: false) { super.moveDown(sender) }
    }

    override func moveUp(_ sender: Any?) {
        if !leaveWrappingRow(down: false, extending: false) { super.moveUp(sender) }
    }

    override func moveDownAndModifySelection(_ sender: Any?) {
        if !leaveWrappingRow(down: true, extending: true) { super.moveDownAndModifySelection(sender) }
    }

    override func moveUpAndModifySelection(_ sender: Any?) {
        if !leaveWrappingRow(down: false, extending: true) { super.moveUpAndModifySelection(sender) }
    }

    private func leaveWrappingRow(down: Bool, extending: Bool) -> Bool {
        guard additionalCarets.isEmpty, let manager = layoutManager as? MarkdownLayoutManager else { return false }
        let selection = selectedRange()
        let caret = down ? NSMaxRange(selection) : selection.location
        manager.ensureLayout(forCharacterRange: NSRange(location: caret, length: 0))
        guard let row = manager.wrappedRow(atCharacter: caret) else { return false }
        let glyph = manager.glyphIndexForCharacter(at: caret)
        guard let fragment = row.fragments.first(where: { NSLocationInRange(glyph, $0.glyphs) }) else { return false }
        let cell = row.fragments.filter { $0.rect.minX == fragment.rect.minX }
        let isEdge = down
            ? !cell.contains { $0.rect.minY > fragment.rect.minY }
            : !cell.contains { $0.rect.minY < fragment.rect.minY }
        guard isEdge else { return false }

        let bounds = manager.bounds(of: row)
        let x = fragment.rect.minX + manager.location(forGlyphAt: glyph).x
        let y = down ? bounds.maxY + 1 : bounds.minY - 1
        let target: Int = if y < 0 {
            0
        } else if y > manager.usedRect(for: textContainer!).maxY {
            textStorage?.length ?? caret
        } else {
            characterIndexForInsertion(at: NSPoint(x: x + textContainerOrigin.x, y: y + textContainerOrigin.y))
        }
        if extending {
            let anchor = down ? selection.location : NSMaxRange(selection)
            setSelectedRange(NSRange(location: min(anchor, target), length: abs(target - anchor)))
        } else {
            setSelectedRange(NSRange(location: target, length: 0))
        }
        scrollRangeToVisible(NSRange(location: target, length: 0))
        return true
    }

    // MARK: - Pinch to zoom

    /// Zooms for a pinch, which the editor anchors itself: left to the
    /// scroll view, it would also slide the page sideways with the fingers.
    var onPinch: ((NSEvent) -> Void)?

    override func magnify(with event: NSEvent) {
        guard let onPinch else { return super.magnify(with: event) }
        onPinch(event)
    }

    /// A two-finger double tap goes back to Actual Size.
    override func smartMagnify(with event: NSEvent) {
        NSApp.sendAction(#selector(MainWindowController.resetZoom(_:)), to: nil, from: self)
    }

    // MARK: - Paste and drop

    /// Images paste as markdown; a URL pasted over a selection makes a link.
    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        if pasteAsMarkdown(from: .general) { return }
        super.paste(sender)
    }

    /// Pastes what needs more than the plain text; false leaves it to that.
    func pasteAsMarkdown(from pasteboard: NSPasteboard) -> Bool {
        insertImages(from: pasteboard, at: selectedRange())
            || pasteLinkOverSelection(from: pasteboard)
            || pasteHTMLAsMarkdown(from: pasteboard)
            || pasteIndentedCodeAsFence(from: pasteboard)
    }

    /// Code copied as plain text, from a terminal or a chat, comes indented,
    /// which markdown reads as an indented code block: one with no fences,
    /// so no language. Pasted on a line of its own, it is fenced instead.
    private func pasteIndentedCodeAsFence(from pasteboard: NSPasteboard) -> Bool {
        guard let storage = textStorage as? MarkdownTextStorage, !isInCodeBlock(),
              let text = pasteboard.string(forType: .string),
              let fenced = Self.fencedCode(fromIndented: text)
        else { return false }
        let range = selectedRange()
        let line = storage.line(at: range.location)
        guard let info = storage.structure.info(forLine: line), info.quoteDepth == 0, info.listDepth == 0 else { return false }
        // Only where the paste fills its lines: inside a paragraph, or a
        // list item's continuation, the indentation is not code.
        let lineText = storage.structure.index.contentRange(ofLine: line, in: storage.text)
        let lastLine = storage.line(at: NSMaxRange(range))
        let lastText = storage.structure.index.contentRange(ofLine: lastLine, in: storage.text)
        let before = storage.text.substring(with: NSRange(location: lineText.location, length: range.location - lineText.location))
        let after = NSMaxRange(range) <= NSMaxRange(lastText)
            ? storage.text.substring(with: NSRange(location: NSMaxRange(range), length: NSMaxRange(lastText) - NSMaxRange(range)))
            : ""
        guard before.allSatisfy(\.isWhitespace), after.allSatisfy(\.isWhitespace) else { return false }
        if replaceAsUndoStep(range, with: fenced, actionName: String(localized: "Paste")) {
            setSelectedRange(NSRange(location: range.location + (fenced as NSString).length, length: 0))
        }
        return true
    }

    /// Text whose every line is indented four columns or more, as a fenced
    /// block of the same code; nil for anything else.
    static func fencedCode(fromIndented text: String) -> String? {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        let endsWithNewline = lines.count > 1 && lines.last?.isEmpty == true
        while let last = lines.last, last.allSatisfy(\.isWhitespace) { lines.removeLast() }
        while let first = lines.first, first.allSatisfy(\.isWhitespace) { lines.removeFirst() }
        guard !lines.isEmpty else { return nil }
        var code: [Substring] = []
        for line in lines {
            let (dedented, removed) = CodeBlock.dedented(line)
            let isBlank = line.allSatisfy(\.isWhitespace)
            // Four columns: a tab counts as one stop.
            guard isBlank || removed > 0 && (line.prefix(removed).contains("\t") || removed >= 4) else { return nil }
            code.append(isBlank ? "" : dedented)
        }
        // A fence longer than any run of backticks opening a line inside.
        let longest = code.map { $0.prefix { $0 == "`" }.count }.max() ?? 0
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return fence + "\n" + code.joined(separator: "\n") + "\n" + fence + (endsWithNewline ? "\n" : "")
    }

    /// Formatted text from a browser or document pastes as markdown. Inside a
    /// code block, and for HTML with no real formatting, the plain text wins.
    private func pasteHTMLAsMarkdown(from pasteboard: NSPasteboard) -> Bool {
        guard let html = pasteboard.string(forType: .html), !isInCodeBlock(),
              let markdown = HTMLToMarkdown.convert(html)
        else { return false }
        let range = selectedRange()
        if replaceAsUndoStep(range, with: markdown, actionName: String(localized: "Paste")) {
            setSelectedRange(NSRange(location: range.location + (markdown as NSString).length, length: 0))
        }
        return true
    }

    private func isInCodeBlock() -> Bool {
        guard let storage = textStorage as? MarkdownTextStorage else { return false }
        let line = storage.line(at: selectedRange().location)
        return storage.structure.info(forLine: line)?.kind.isCode ?? false
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        // Markdown files dropped in open as tabs rather than pasting their paths.
        let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let markdown = files.filter(Workspace.isMarkdown)
        if !markdown.isEmpty, markdown.count == files.count {
            onOpenFiles?(markdown)
            return true
        }
        guard isEditable else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        let location = characterIndexForInsertion(at: point)
        if insertImages(from: sender.draggingPasteboard, at: NSRange(location: location, length: 0)) {
            window?.makeFirstResponder(self)
            return true
        }
        return super.performDragOperation(sender)
    }

    private func insertImages(from pasteboard: NSPasteboard, at range: NSRange) -> Bool {
        let files = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter(ImageImporter.isImageFile)
        var markdown: [String] = []
        if !files.isEmpty {
            markdown = files.map { ImageImporter.markdown(forImageAt: $0, documentURL: documentURL()) }
        } else if pasteboard.string(forType: .string) == nil,
                  let image = NSImage(pasteboard: pasteboard) {
            // Raw image data, as from a screenshot: it needs a file of its own.
            do {
                let saved = try ImageImporter.save(image, besideDocument: documentURL())
                markdown = [ImageImporter.markdown(forImageAt: saved, documentURL: documentURL())]
            } catch {
                if let window { NSAlert(error: error).beginSheetModal(for: window) }
                return true
            }
        }
        guard !markdown.isEmpty else { return false }

        let insertion = markdown.joined(separator: "\n")
        if replaceAsUndoStep(range, with: insertion, actionName: String(localized: "Insert Image")) {
            setSelectedRange(NSRange(location: range.location + (insertion as NSString).length, length: 0))
        }
        return true
    }

    private func pasteLinkOverSelection(from pasteboard: NSPasteboard) -> Bool {
        let selection = selectedRange()
        guard selection.length > 0,
              let pasted = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pasted.contains(where: \.isWhitespace),
              let url = URL(string: pasted), let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme),
              let storage = textStorage
        else { return false }
        let selected = storage.mutableString.substring(with: selection)
        guard !selected.contains("\n") else { return false }
        let link = "[\(selected)](\(pasted))"
        if replaceAsUndoStep(selection, with: link, actionName: String(localized: "Paste Link")) {
            setSelectedRange(NSRange(location: selection.location + (link as NSString).length, length: 0))
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        if unfoldIndicator(at: event) { return }
        // ⌥-click adds a caret; ⌥-drag still makes a column selection.
        if isEditable, event.modifierFlags.contains(.option), !event.modifierFlags.contains(.command) {
            let before = editTargets
            super.mouseDown(with: event)
            if selectedRanges.count == 1, selectedRange().length == 0, before.allSatisfy({ $0.length == 0 }) {
                let caret = selectedRange().location
                additionalCarets = Array(Set(before.map(\.location)).subtracting([caret])).sorted()
            }
            return
        }
        guard let index = characterIndex(under: event) else {
            return super.mouseDown(with: event)
        }
        if event.modifierFlags.contains(.command),
           let destination = textStorage?.attribute(.mdLink, at: index, effectiveRange: nil) as? String {
            openLink(destination)
            return
        }
        if singleClickLinks, event.clickCount == 1,
           event.modifierFlags.intersection([.shift, .option, .control]).isEmpty,
           let destination = textStorage?.attribute(.mdLink, at: index, effectiveRange: nil) as? String {
            // Let AppKit track the mouse first so dragging across a link selects
            // its text; a plain click leaves an empty selection and opens it.
            super.mouseDown(with: event)
            if selectedRange().length == 0 {
                openLink(destination)
            }
            return
        }
        if toggleTaskBox(at: index) { return }
        super.mouseDown(with: event)
    }

    private func openLink(_ destination: String) {
        if destination.isEmpty {
            NSSound.beep()  // a reference whose definition is missing
        } else {
            onOpenLink?(destination)
        }
    }

    /// A click on a folded heading's ⋯ chip unfolds it.
    private func unfoldIndicator(at event: NSEvent) -> Bool {
        guard let storage = textStorage as? MarkdownTextStorage, !storage.foldedHeadings.isEmpty,
              let layoutManager = layoutManager as? MarkdownLayoutManager
        else { return false }
        let point = convert(event.locationInWindow, from: nil)
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        for heading in storage.foldedHeadings {
            if let chip = layoutManager.foldIndicatorRect(forHeadingLine: heading), chip.insetBy(dx: -3, dy: -3).contains(containerPoint) {
                storage.setFolded(false, headingLine: heading)
                return true
            }
        }
        return false
    }

    /// The pointing hand over links (on hover in locked Read mode, or while
    /// Command is held), so they look clickable.
    override func mouseMoved(with event: NSEvent) {
        let index = characterIndex(under: event)
        let point = convert(event.locationInWindow, from: nil)
        onHoverCharacter?(index, point)
        if (singleClickLinks || event.modifierFlags.contains(.command)),
           let index,
           textStorage?.attribute(.mdLink, at: index, effectiveRange: nil) != nil {
            NSCursor.pointingHand.set()
            return
        }
        super.mouseMoved(with: event)
    }

    /// The character whose glyph is actually under the pointer, not merely
    /// the nearest one, so clicks in empty space keep their usual meaning.
    private func characterIndex(under event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: containerPoint, in: textContainer, fractionOfDistanceThroughGlyph: nil)
        guard glyph < layoutManager.numberOfGlyphs else { return nil }
        let bounds = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        // A little slack makes the small checkbox easier to hit.
        guard bounds.insetBy(dx: -3, dy: -2).contains(containerPoint) else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        return index < storage.length ? index : nil
    }

    /// Flips `[ ]` and `[x]` as one undoable edit, leaving the caret alone.
    func toggleTaskBox(at index: Int) -> Bool {
        guard isEditable,
              let storage = textStorage,
              let raw = storage.attribute(.mdMarker, at: index, effectiveRange: nil) as? Int,
              let kind = MarkerKind(rawValue: raw),
              kind == .taskChecked || kind == .taskUnchecked
        else { return false }

        let range = NSRange(location: index, length: 1)
        let replacement = kind == .taskChecked ? " " : "x"
        let selection = selectedRanges
        let name = kind == .taskChecked ? String(localized: "Uncheck Task") : String(localized: "Check Task")
        guard replaceAsUndoStep(range, with: replacement, actionName: name) else { return true }
        selectedRanges = selection
        return true
    }
}

extension NSTextView {
    /// Replaces text as an undo step of its own, under a name for the Edit
    /// menu: not folded into the typing before it, and not extended by the
    /// typing after. (`insertText` counts as typing, and coalesces.)
    @discardableResult
    func replaceAsUndoStep(_ range: NSRange, with replacement: String, actionName: String?) -> Bool {
        guard let textStorage else { return false }
        let markdownView = self as? MarkdownTextView
        markdownView?.isReplacingAsCommand = true
        defer { markdownView?.isReplacingAsCommand = false }
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: replacement) else { return false }
        textStorage.replaceCharacters(in: range, with: replacement)
        didChangeText()
        breakUndoCoalescing()
        if let actionName { undoManager?.setActionName(actionName) }
        return true
    }
}
