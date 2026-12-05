import AppKit
import MarkdownKit

/// The popover that shows a proofread before it is applied: the selection
/// with the corrections marked, and Replace or Cancel.
final class ProofreadViewController: NSViewController {
    var onReplace: (() -> Void)?
    var onCancel: (() -> Void)?

    private static let width: CGFloat = 380
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let replaceButton = NSButton(title: String(localized: "Replace"), target: nil, action: nil)
    private let cancelButton = NSButton(title: String(localized: "Cancel"), target: nil, action: nil)

    override func loadView() {
        spinner.style = .spinning
        spinner.controlSize = .small
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.lineBreakMode = .byWordWrapping
        status.maximumNumberOfLines = 0
        status.preferredMaxLayoutWidth = Self.width - 50

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.isHidden = true

        replaceButton.target = self
        replaceButton.action = #selector(replace(_:))
        replaceButton.keyEquivalent = "\r"
        replaceButton.isEnabled = false
        cancelButton.target = self
        cancelButton.action = #selector(cancel(_:))
        cancelButton.keyEquivalent = "\u{1b}"

        let title = NSTextField(labelWithString: String(localized: "Proofread"))
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let statusRow = NSStackView(views: [spinner, status])
        statusRow.spacing = 6
        let buttons = NSStackView(views: [NSView(), cancelButton, replaceButton])
        buttons.spacing = 8
        let stack = NSStackView(views: [title, statusRow, scrollView, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [scrollView, buttons] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
        }

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            container.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        scrollHeight = scrollView.heightAnchor.constraint(equalToConstant: 0)
        scrollHeight?.isActive = true
        view = container
        showWorking()
    }

    private var scrollHeight: NSLayoutConstraint?

    func showWorking() {
        spinner.isHidden = false
        spinner.startAnimation(nil)
        status.stringValue = String(localized: "Proofreading…")
        scrollView.isHidden = true
        replaceButton.isEnabled = false
    }

    /// A long selection goes to the model a few paragraphs at a time.
    func showProgress(done: Int, total: Int) {
        guard total > 1 else { return }
        status.stringValue = String(localized: "Proofreading… \(done) of \(total)")
    }

    /// `skipped` gives why each part left as it was could not be proofread.
    func show(original: String, corrected: String, skipped: [String] = []) {
        stopSpinner()
        let segments = Proofreader.diff(original, corrected)
        let note = skipped.first.map { String(localized: "Some paragraphs were left as they were: \($0)") }
        guard segments.contains(where: { $0.kind != .same }) else {
            status.stringValue = note ?? String(localized: "No changes suggested.")
            replaceButton.isEnabled = false
            return
        }
        status.isHidden = note == nil
        status.stringValue = note ?? ""
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        textView.textStorage?.setAttributedString(Proofreader.attributedDiff(segments, font: font))
        scrollView.isHidden = false
        // As tall as the text, up to a point, then it scrolls.
        if let layoutManager = textView.layoutManager, let container = textView.textContainer {
            container.containerSize = NSSize(width: Self.width - 28 - 4, height: .greatestFiniteMagnitude)
            layoutManager.ensureLayout(for: container)
            let height = layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2
            scrollHeight?.constant = min(max(height, 24), 280)
        }
        replaceButton.isEnabled = true
        view.window?.makeFirstResponder(replaceButton)
    }

    func show(error message: String) {
        stopSpinner()
        status.isHidden = false
        status.stringValue = message
        replaceButton.isEnabled = false
    }

    private func stopSpinner() {
        spinner.stopAnimation(nil)
        spinner.isHidden = true
    }

    @objc private func replace(_ sender: Any?) { onReplace?() }
    @objc private func cancel(_ sender: Any?) { onCancel?() }
}

/// One proofread under way: the text it started from, the model's work,
/// and the popover showing it. Closing the popover stops the model.
@MainActor
final class ProofreadSession: NSObject, NSPopoverDelegate {
    let range: NSRange
    let original: String
    private(set) var corrected: String?
    private weak var textView: MarkdownTextView?
    private let controller = ProofreadViewController()
    private let popover = NSPopover()
    private var task: Task<Void, Never>?

    init(textView: MarkdownTextView, range: NSRange, original: String) {
        self.textView = textView
        self.range = range
        self.original = original
        super.init()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.delegate = self
        controller.onCancel = { [weak self] in self?.popover.performClose(nil) }
        controller.onReplace = { [weak self] in self?.replace() }
    }

    func start(anchor: NSRect) {
        guard let textView else { return }
        popover.show(relativeTo: anchor, of: textView, preferredEdge: .maxY)
        let original = original
        let startsDocument = range.location == 0
        let keptLines = textView.keptLines(in: range)
        task = Task { [weak self] in
            do {
                let outcome = try await Proofreader.proofread(original, startsDocument: startsDocument, keptLines: keptLines) { [weak self] done, total in
                    self?.controller.showProgress(done: done, total: total)
                }
                guard !Task.isCancelled, let self else { return }
                self.corrected = outcome.text
                self.controller.show(original: original, corrected: outcome.text, skipped: outcome.skipped)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.controller.show(error: Proofreader.message(for: error))
            }
        }
    }

    private func replace() {
        guard let textView, let corrected else { return }
        if textView.applyProofread(corrected, to: range, original: original) {
            popover.performClose(nil)
        } else {
            NSSound.beep()
            controller.show(error: String(localized: "The text has changed since. Proofread it again."))
        }
    }

    func popoverDidClose(_ notification: Notification) {
        task?.cancel()
        task = nil
        if textView?.proofreadSession === self { textView?.proofreadSession = nil }
    }
}

extension MarkdownTextView {
    /// Proofread is offered for a selection of prose: one selection, not in code.
    var canProofreadSelection: Bool {
        guard selectedRanges.count == 1, additionalCarets.isEmpty else { return false }
        let selection = selectedRange()
        guard selection.length > 0 else { return false }
        guard let storage = textStorage as? MarkdownTextStorage else { return true }
        let text = storage.mutableString.substring(with: selection)
        guard text.contains(where: \.isLetter) else { return false }
        // Some of it must be prose: code and the like are left alone.
        let first = storage.line(at: selection.location), last = storage.line(at: NSMaxRange(selection) - 1)
        return (first...last).contains { !Self.keepsAsIs(storage.structure.info(forLine: $0)?.kind) }
    }

    /// Lines Proofread leaves alone: code, math, front matter, HTML, link definitions.
    static func keepsAsIs(_ kind: BlockKind?) -> Bool {
        guard let kind else { return false }
        switch kind {
        case .htmlBlock, .linkReferenceDefinition: return true
        default: return kind.isCode
        }
    }

    /// The selection's lines to leave alone, counted from its first.
    func keptLines(in range: NSRange) -> Set<Int> {
        guard let storage = textStorage as? MarkdownTextStorage, range.length > 0 else { return [] }
        let first = storage.line(at: range.location), last = storage.line(at: NSMaxRange(range) - 1)
        return Set((first...last).filter { Self.keepsAsIs(storage.structure.info(forLine: $0)?.kind) }.map { $0 - first })
    }

    @objc func proofreadSelection(_ sender: Any?) {
        guard canProofreadSelection, let storage = textStorage else { return NSSound.beep() }
        let range = selectedRange()
        guard range.length > 0 else { return NSSound.beep() }
        proofreadSession?.close()
        let session = ProofreadSession(textView: self, range: range, original: storage.mutableString.substring(with: range))
        proofreadSession = session
        session.start(anchor: proofreadAnchor(for: range))
    }

    /// Replaces the proofread text as one undo step, if it is still there.
    @discardableResult
    func applyProofread(_ corrected: String, to range: NSRange, original: String) -> Bool {
        guard let storage = textStorage, NSMaxRange(range) <= storage.length,
              storage.mutableString.substring(with: range) == original
        else { return false }
        guard corrected != original else { return true }
        guard replaceAsUndoStep(range, with: corrected, actionName: String(localized: "Proofread")) else { return false }
        setSelectedRange(NSRange(location: range.location, length: (corrected as NSString).length))
        return true
    }

    /// Where the popover points: the part of the selection on screen.
    private func proofreadAnchor(for range: NSRange) -> NSRect {
        guard let layoutManager, let textContainer else { return visibleRect }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        let visible = rect.intersection(visibleRect)
        return visible.isEmpty ? NSRect(x: visibleRect.midX, y: visibleRect.midY, width: 1, height: 1) : visible
    }
}

private extension ProofreadSession {
    func close() { popover.performClose(nil) }
}
