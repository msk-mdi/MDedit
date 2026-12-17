import AppKit
import MarkdownKit

/// Where the editor stops looking like a source view.
///
/// Two jobs, both of which TextKit 1 hands you directly: markers carrying
/// `.mdConcealed` generate no glyphs at all, and block decoration — code
/// backgrounds, quote bars, table stripes, rules — is painted behind the text.
final class MarkdownLayoutManager: NSLayoutManager {
    var theme: Theme = .light

    /// In focus mode, the range left at full contrast; everything else dims.
    var focusRange: NSRange?

    /// Text gliding into place after a line revealed or hid its markdown.
    var revealMotion: RevealMotion?

    private var substituteGlyphs: [String: CGGlyph] = [:]

    override init() {
        super.init()
        delegate = self
        // Custom glyph generation and non-contiguous layout do not mix: the
        // layout manager throws filling glyph holes it never generated.
        allowsNonContiguousLayout = false
        typesetter = TableTypesetter()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Focus mode dims every line but the one being written.
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        drawThroughMotion(glyphsToShow, at: origin) { super.drawGlyphs(forGlyphRange: $0, at: $1) }
        drawInlineMath(forGlyphRange: glyphsToShow, at: origin)
        guard let focusRange, let container = textContainers.first else { return }

        let focusGlyphs = glyphRange(forCharacterRange: focusRange, actualCharacterRange: nil)
        theme.canvas.withAlphaComponent(0.55).setFill()
        enumerateLineFragments(forGlyphRange: glyphsToShow) { rect, _, _, lineGlyphRange, _ in
            guard NSIntersectionRange(lineGlyphRange, focusGlyphs).length == 0 else { return }
            var dim = rect.offsetBy(dx: origin.x, dy: origin.y)
            // A wrapping table's cells sit side by side: each dims its own.
            let isCell = self.wrappedRow(atCharacter: self.characterIndexForGlyph(at: lineGlyphRange.location)) != nil
            if !isCell { dim.size.width = container.size.width }
            dim.fill(using: .sourceOver)
        }
    }

    /// Typeset formulas sit on the baseline of the invisible glyph kerned
    /// to make room for them.
    private func drawInlineMath(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.mdMath, in: characters) { value, range, _ in
            guard let math = value as? InlineImage else { return }
            let glyph = glyphIndexForCharacter(at: range.location)
            guard glyph < numberOfGlyphs, attribute(forGlyphAt: glyph) else { return }
            let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let baseline = location(forGlyphAt: glyph)
            let frame = NSRect(
                x: origin.x + fragment.minX + baseline.x,
                y: origin.y + fragment.minY + baseline.y - (math.size.height - math.descent),
                width: math.size.width,
                height: math.size.height
            )
            math.image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    /// Whether a glyph is drawn at all; folded and concealed ones are not.
    private func attribute(forGlyphAt glyph: Int) -> Bool {
        !isConcealed(glyph: glyph)
    }

    /// Whether a glyph is concealed markup: a null glyph, or, opening a
    /// line, a control glyph of no width.
    func isConcealed(glyph: Int) -> Bool {
        let property = propertyForGlyph(at: glyph)
        if property.contains(.null) { return true }
        guard property.contains(.controlCharacter), let storage = textStorage else { return false }
        return storage.attribute(.mdConcealed, at: characterIndexForGlyph(at: glyph), effectiveRange: nil) != nil
    }

    // MARK: - Block decoration

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        drawBackgroundThroughMotion(glyphsToShow, at: origin) { drawDecoratedBackground(forGlyphRange: $0, at: $1) }
    }

    /// An edit renumbers the glyphs a motion refers to, so it stops there.
    override func processEditing(
        for textStorage: NSTextStorage,
        edited editMask: NSTextStorageEditActions,
        range newCharRange: NSRange,
        changeInLength delta: Int,
        invalidatedRange invalidatedCharRange: NSRange
    ) {
        if editMask.contains(.editedCharacters) { revealMotion = nil }
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta, invalidatedRange: invalidatedCharRange)
    }

    /// Redraws the margins above the first line and below the last when a
    /// restyle reaches them: a code card's padding lies there, outside every
    /// line, so a card at either end of the document left its old edge
    /// behind when a fence hid or the block went. Asks for no layout, which
    /// would generate glyphs while the storage is still editing.
    func invalidateMargins(forCharacterRange range: NSRange) {
        guard let storage = textStorage else { return }
        let atStart = range.location == 0
        let atEnd = NSMaxRange(range) >= storage.length
        guard atStart || atEnd else { return }
        let reach = Metrics.codeCardPadding + 2 * Metrics.codeCardRadius
        // Where the text ended before this change; the card's old bottom
        // edge sat just under it.
        let targets = textContainers.compactMap { container in
            container.textView.map { ($0, usedRect(for: container).maxY) }
        }
        // Restyling runs on the main thread, like every edit to the storage.
        MainActor.assumeIsolated {
            for (textView, usedBottom) in targets {
                let origin = textView.textContainerOrigin
                let bounds = textView.bounds
                if atStart {
                    textView.setNeedsDisplay(NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: origin.y + reach), avoidAdditionalLayout: true)
                }
                if atEnd {
                    let top = max(bounds.minY, origin.y + usedBottom - reach)
                    textView.setNeedsDisplay(NSRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bounds.maxY - top)), avoidAdditionalLayout: true)
                }
            }
        }
    }

    private func drawDecoratedBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        // The selection and highlights go over the decoration, not under it:
        // a code card drawn after them hid what was selected in it.
        defer { super.drawBackground(forGlyphRange: glyphsToShow, at: origin) }
        guard let storage = textStorage, let container = textContainers.first else { return }

        let characterRange = self.characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)

        // Each code block is filled once, as a whole, wherever its lines start,
        // and so is each row of a wrapping table.
        var drawnCodeBlocks = Set<Int>()
        var drawnRows = Set<Int>()

        enumerateLineFragments(forGlyphRange: glyphsToShow) { fragmentRect, usedRect, _, lineGlyphRange, _ in
            let lineCharacters = self.characterRange(forGlyphRange: lineGlyphRange, actualGlyphRange: nil)
            guard lineCharacters.location < storage.length else { return }
            let attributes = storage.attributes(at: lineCharacters.location, effectiveRange: nil)
            // Folded lines are a hair tall; nothing of theirs is drawn.
            if attributes[.mdFolded] != nil { return }
            // An image sits in the space its paragraph reserved above the
            // first line, so only the paragraph's first fragment draws it; a
            // preview below a line goes in the space after its last fragment.
            if let inline = attributes[.mdImage] as? InlineImage,
               inline.below
                   ? self.isLastFragmentOfParagraph(lineCharacters, in: storage)
                   : self.isFirstFragmentOfParagraph(lineCharacters.location, in: storage) {
                let indent = (attributes[.paragraphStyle] as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
                var x = origin.x + container.lineFragmentPadding + indent
                if inline.centered {
                    let column = container.size.width - 2 * container.lineFragmentPadding - indent
                    x += max(0, (column - inline.size.width) / 2)
                }
                let frame = NSRect(
                    x: x,
                    y: (inline.below ? usedRect.maxY + Metrics.imageSpacing * 2 : fragmentRect.minY + Metrics.imageSpacing) + origin.y,
                    width: inline.size.width,
                    height: inline.size.height
                )
                inline.image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }

            // The number first, which most lines have not: it is a lookup,
            // the other two scan the paragraph and its markers.
            if let markdown = storage as? MarkdownTextStorage, markdown.numberHeadings,
               let number = markdown.headingNumber(forLine: markdown.line(at: lineCharacters.location)),
               self.isFirstFragmentOfParagraph(lineCharacters.location, in: storage),
               // Revealed markers hang where the number would go.
               self.hangingMarkers(at: lineCharacters.location, in: storage) == nil {
                self.drawHeadingNumber(number, glyphRange: lineGlyphRange, fragment: fragmentRect, attributes: attributes, origin: origin)
            }

            var rect = usedRect.offsetBy(dx: origin.x, dy: origin.y)
            // Decoration spans the text column, not just the glyphs that were
            // used. `origin` already accounts for the container inset.
            rect.origin.x = origin.x
            rect.size.width = container.size.width

            if attributes[.mdCodeBlock] != nil {
                let block = self.codeBlockRange(containing: lineCharacters.location, in: storage, within: characterRange)
                if drawnCodeBlocks.insert(block.range.location).inserted {
                    self.drawCodeCard(for: block, in: container, origin: origin)
                }
            }

            if let grid = attributes[.mdTableRow] as? TableGrid, grid.wrapping != nil {
                if let row = self.wrappedRow(atCharacter: lineCharacters.location), drawnRows.insert(row.line.location).inserted {
                    let bounds = self.bounds(of: row)
                    let left = origin.x + container.lineFragmentPadding + grid.indent
                    self.drawTableRow(grid, in: NSRect(x: left, y: origin.y + bounds.minY, width: grid.edges.last ?? 0, height: bounds.height))
                }
            } else if let grid = attributes[.mdTableRow] as? TableGrid {
                let left = origin.x + container.lineFragmentPadding + grid.indent
                self.drawTableRow(grid, in: NSRect(x: left, y: origin.y + fragmentRect.minY, width: grid.edges.last ?? 0, height: grid.height))
            } else if attributes[.mdTableRow] != nil {
                self.theme.codeBackground.withAlphaComponent(0.5).setFill()
                rect.fill()
            }

            if let depth = attributes[.mdQuoteDepth] as? Int, depth > 0 {
                self.theme.quoteBar.setFill()
                for level in 0..<depth {
                    let bar = NSRect(
                        x: rect.minX + CGFloat(level) * 22 + 4,
                        y: rect.minY,
                        width: 3,
                        height: rect.height
                    )
                    NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
                }
            }

            if attributes[.mdThematicBreak] != nil {
                self.theme.rule.setFill()
                let rule = NSRect(
                    x: rect.minX + 4,
                    y: rect.midY - 0.5,
                    width: rect.width - 8,
                    height: 1
                )
                rule.fill()
            }
        }

        // A folded heading ends in a ⋯ chip, which unfolds it when clicked.
        if let markdown = storage as? MarkdownTextStorage, !markdown.foldedHeadings.isEmpty {
            let lines = markdown.line(at: characterRange.location)...markdown.line(at: NSMaxRange(characterRange))
            for heading in markdown.foldedHeadings where lines.contains(heading) {
                guard let chip = foldIndicatorRect(forHeadingLine: heading) else { continue }
                drawFoldIndicator(in: chip.offsetBy(dx: origin.x, dy: origin.y))
            }
        }

        // Inline code gets a rounded chip behind it.
        storage.enumerateAttribute(.mdInlineCode, in: characterRange) { value, range, _ in
            guard value != nil else { return }
            let glyphRange = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            // In a wrapping table row TextKit's enclosing rects run to the
            // edge of the cell, or past it: the chip goes round the glyphs.
            if let row = self.wrappedRow(atCharacter: range.location) {
                for rect in self.inlineCodeRects(for: glyphRange, in: row) {
                    let chip = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: 1)
                    self.theme.codeBackground.setFill()
                    NSBezierPath(roundedRect: chip, xRadius: 3, yRadius: 3).fill()
                }
                return
            }
            self.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: container
            ) { rect, _ in
                let chip = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: 1)
                self.theme.codeBackground.setFill()
                NSBezierPath(roundedRect: chip, xRadius: 3, yRadius: 3).fill()
            }
        }
    }

    /// Whether the character at an index is in a code block.
    private func isCode(at index: Int, in storage: NSTextStorage) -> Bool {
        index >= 0 && index < storage.length && storage.attribute(.mdCodeBlock, at: index, effectiveRange: nil) != nil
    }

    /// Whether a bare line break between code lines is a blank line inside
    /// one indented block, the only kind left unstyled. Between a fence and
    /// another block it separates two cards: bridged, a fenced block one
    /// blank line above another merged with it into a single card.
    private func isBlankInsideBlock(at index: Int, in storage: NSTextStorage) -> Bool {
        guard let markdown = storage as? MarkdownTextStorage else { return true }
        let line = markdown.line(at: index)
        return markdown.structure.info(forLine: line - 1)?.kind == .indentedCode
            && markdown.structure.info(forLine: line + 1)?.kind == .indentedCode
    }

    /// The part of a code block being drawn.
    private struct CodeBlockPart {
        var range: NSRange
        /// The block goes on before or after what is drawn.
        var continuesBefore: Bool
        var continuesAfter: Bool
    }

    /// The code block around a character, across line breaks whether or not
    /// the breaks themselves carry the attribute — looked for only a little
    /// past the characters being drawn: following a long block to its ends,
    /// a line at a time, on every redraw cost tens of milliseconds.
    private func codeBlockRange(containing index: Int, in storage: NSTextStorage, within drawn: NSRange) -> CodeBlockPart {
        let text = Self.text(of: storage)
        // Two characters either side: enough to see a line break and the code beyond it.
        let lower = max(0, drawn.location - 2)
        let window = NSRange(location: lower, length: min(storage.length, NSMaxRange(drawn) + 2) - lower)
        var start = index
        var end = index
        func effective(_ at: Int) -> NSRange {
            var range = NSRange()
            storage.attribute(.mdCodeBlock, at: at, longestEffectiveRange: &range, in: window)
            return range
        }
        let range = effective(index)
        start = range.location
        end = NSMaxRange(range)
        var continuesBefore = false
        var continuesAfter = false
        func bridgesBefore(_ start: Int) -> Bool {
            start >= 2 && text.character(at: start - 1) == 0x0A && isCode(at: start - 2, in: storage)
                && isBlankInsideBlock(at: start - 1, in: storage)
        }
        func bridgesAfter(_ end: Int) -> Bool {
            end < storage.length - 1 && text.character(at: end) == 0x0A && isCode(at: end + 1, in: storage)
                && isBlankInsideBlock(at: end, in: storage)
        }
        while true {
            if start <= window.location, isCode(at: start - 1, in: storage) || bridgesBefore(start) {
                continuesBefore = true
                break
            }
            if isCode(at: start - 1, in: storage) {
                start = effective(start - 1).location
            } else if bridgesBefore(start) {
                start = effective(start - 2).location
            } else { break }
        }
        while true {
            if end >= NSMaxRange(window), isCode(at: end, in: storage) || bridgesAfter(end) {
                continuesAfter = true
                break
            }
            if isCode(at: end, in: storage) {
                end = NSMaxRange(effective(end))
            } else if bridgesAfter(end) {
                end = NSMaxRange(effective(end + 1))
            } else { break }
        }
        return CodeBlockPart(
            range: NSRange(location: start, length: end - start),
            continuesBefore: continuesBefore,
            continuesAfter: continuesAfter
        )
    }

    /// Fills a code block as one card with rounded corners, around the
    /// lines that show text. Hidden fences are left outside it: their
    /// concealed glyphs ride on the line before, which would otherwise
    /// stretch the card over empty space.
    ///
    /// Only the part among the glyphs being drawn is looked at: walking
    /// every line of a long block on each redraw cost a tenth of a second.
    /// Where the block goes on past them, the card does too, out of sight.
    private func drawCodeCard(for block: CodeBlockPart, in container: NSTextContainer, origin: NSPoint) {
        guard let storage = textStorage else { return }
        let glyphs = glyphRange(forCharacterRange: block.range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return }
        let startsHere = !block.continuesBefore
        let endsHere = !block.continuesAfter
        let text = Self.text(of: storage)
        var top: CGFloat?
        var bottom: CGFloat = 0
        var firstTop: CGFloat?
        var lastBottom: CGFloat = 0
        enumerateLineFragments(forGlyphRange: glyphs) { _, usedRect, _, lineGlyphs, _ in
            if firstTop == nil { firstTop = usedRect.minY }
            lastBottom = usedRect.maxY
            let shown = lineGlyphs.intersection(glyphs) ?? NSRange(location: 0, length: 0)
            let showsText = (shown.location..<NSMaxRange(shown)).contains { glyph in
                guard self.attribute(forGlyphAt: glyph) else { return false }
                let character = self.characterIndexForGlyph(at: glyph)
                guard character < text.length else { return false }
                // Code lines left blank inside a block still belong to it;
                // only line breaks and hidden markers do not count.
                let unit = text.character(at: character)
                return unit != 0x0A && unit != 0x0D
                    || storage.attribute(.mdMarker, at: character, effectiveRange: nil) == nil
                        && self.isBlankCodeLine(at: character, in: text)
            }
            guard showsText else { return }
            if top == nil { top = usedRect.minY }
            bottom = usedRect.maxY
        }
        let padding = Metrics.codeCardPadding
        // Far enough past the edge that neither padding nor a rounded corner shows.
        let overhang = padding + 2 * Metrics.codeCardRadius
        if !startsHere, let firstTop { top = firstTop - overhang }
        if !endsHere { bottom = lastBottom + overhang }
        guard let top, bottom > top else { return }
        let card = NSRect(
            x: origin.x,
            y: origin.y + top - padding,
            width: container.size.width,
            height: bottom - top + 2 * padding
        )
        theme.codeBackground.setFill()
        NSBezierPath(roundedRect: card, xRadius: Metrics.codeCardRadius, yRadius: Metrics.codeCardRadius).fill()
    }

    /// Whether the line break at an index ends an empty line.
    private func isBlankCodeLine(at index: Int, in text: NSString) -> Bool {
        index == 0 || text.character(at: index - 1) == 0x0A
    }

    /// A table row's cell lines, as in rendered output: each row draws the
    /// line above it, the last also the one below; the header is shaded.
    private func drawTableRow(_ grid: TableGrid, in row: NSRect) {
        if grid.isHeader {
            theme.codeBackground.setFill()
            row.fill()
        }
        theme.rule.setFill()
        NSRect(x: row.minX, y: row.minY, width: row.width, height: 1).fill()
        if grid.isLast {
            NSRect(x: row.minX, y: row.maxY - 1, width: row.width, height: 1).fill()
        }
        let edges = grid.isDelimiter ? [grid.edges.first, grid.edges.last].compactMap(\.self) : grid.edges
        for (index, edge) in edges.enumerated() {
            // The last edge sits inside the row, so the grid is as wide as measured.
            let x = row.minX + edge - (index == edges.count - 1 ? 1 : 0)
            NSRect(x: x, y: row.minY, width: 1, height: row.height).fill()
        }
    }

    /// Draws a heading's outline number in the margin, right-aligned against
    /// the text column and on the heading's baseline.
    private func drawHeadingNumber(
        _ number: String,
        glyphRange: NSRange,
        fragment: NSRect,
        attributes: [NSAttributedString.Key: Any],
        origin: NSPoint
    ) {
        guard let font = attributes[.font] as? NSFont, let container = textContainers.first else { return }
        let numberFont = FontCache.font(font, withoutTraits: .boldFontMask)
        let label = NSAttributedString(string: number, attributes: [
            .font: numberFont,
            .foregroundColor: theme.marker,
        ])
        let baseline = location(forGlyphAt: glyphRange.location).y
        let size = label.size()
        let indent = (attributes[.paragraphStyle] as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
        let right = origin.x + container.lineFragmentPadding + indent - 10
        label.draw(at: NSPoint(x: right - size.width, y: origin.y + fragment.minY + baseline - numberFont.ascender))
    }

    /// Where a folded heading's ⋯ chip sits, in container coordinates: just
    /// past the heading's last glyph, centred on its line.
    func foldIndicatorRect(forHeadingLine line: Int) -> NSRect? {
        guard let storage = textStorage as? MarkdownTextStorage, line < storage.structure.lineCount,
              let container = textContainers.first
        else { return nil }
        let content = storage.structure.index.contentRange(ofLine: line, in: storage.text)
        let last = max(content.location, NSMaxRange(content) - 1)
        guard last < storage.length else { return nil }
        let glyphs = glyphRange(forCharacterRange: NSRange(location: last, length: 1), actualCharacterRange: nil)
        guard glyphs.location < numberOfGlyphs else { return nil }
        let used = lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let glyphBounds = boundingRect(forGlyphRange: glyphs, in: container)
        let height: CGFloat = 16
        let lineBox = glyphBounds.height > 0 ? glyphBounds : used
        return NSRect(x: max(used.maxX, glyphBounds.maxX) + 8, y: lineBox.midY - height / 2, width: 26, height: height)
    }

    private func drawFoldIndicator(in rect: NSRect) {
        theme.codeBackground.setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        let dots = NSAttributedString(string: "⋯", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .bold),
            .foregroundColor: theme.secondaryText,
        ])
        let size = dots.size()
        dots.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    /// A fragment's characters start after any concealed glyphs, so the
    /// paragraph's first fragment is the one with only concealed text before it.
    private func isFirstFragmentOfParagraph(_ location: Int, in storage: NSTextStorage) -> Bool {
        let start = Self.text(of: storage).paragraphRange(for: NSRange(location: location, length: 0)).location
        // Run by run, not character by character: a long wrapped paragraph
        // asks this once per fragment.
        var index = start
        while index < location {
            var run = NSRange()
            guard storage.attribute(.mdConcealed, at: index, longestEffectiveRange: &run, in: NSRange(location: index, length: location - index)) != nil
            else { return false }
            index = NSMaxRange(run)
        }
        return true
    }

    private func isLastFragmentOfParagraph(_ lineCharacters: NSRange, in storage: NSTextStorage) -> Bool {
        let paragraph = Self.text(of: storage).paragraphRange(for: NSRange(location: lineCharacters.location, length: 0))
        return NSMaxRange(lineCharacters) >= NSMaxRange(paragraph)
    }

    /// The characters, without copying them out of a markdown storage.
    private static func text(of storage: NSTextStorage) -> NSString {
        (storage as? MarkdownTextStorage)?.text ?? storage.string as NSString
    }

    /// The glyph for a replacement character in a given font, cached.
    fileprivate func glyph(for replacement: String, in font: NSFont) -> CGGlyph? {
        let key = "\(replacement)-\(font.fontName)-\(font.pointSize)"
        if let cached = substituteGlyphs[key] { return cached }
        var characters: [UniChar] = Array(replacement.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font as CTFont, &characters, &glyphs, characters.count),
              let glyph = glyphs.first, glyph != 0
        else { return nil }
        substituteGlyphs[key] = glyph
        return glyph
    }
}

// MARK: - Wrapping table rows

/// `TableTypesetter` lays each cell of a wrapping table row out in its own
/// column, so the row's line fragments go down each cell and back up for the
/// next. TextKit searches fragments as if they only went down, so finding the
/// glyphs in a rect, or under a point, is done here for those rows.
extension MarkdownLayoutManager {
    struct WrappedRow {
        /// The row's line of markdown.
        var line: NSRange
        var grid: TableGrid
        var wrapping: TableGrid.Wrapping
        /// Its line fragments, a line of a cell each, in glyph order.
        var fragments: [(rect: NSRect, glyphs: NSRange)]
    }

    /// The wrapping table row a character is in, laid out.
    func wrappedRow(atCharacter index: Int) -> WrappedRow? {
        guard let storage = textStorage, index >= 0, index < storage.length else { return nil }
        let line = Self.text(of: storage).lineRange(for: NSRange(location: index, length: 0))
        guard let grid = storage.attribute(.mdTableRow, at: line.location, effectiveRange: nil) as? TableGrid,
              let wrapping = grid.wrapping
        else { return nil }
        let start = glyphIndexForCharacter(at: line.location)
        let end = NSMaxRange(line) >= storage.length ? numberOfGlyphs : glyphIndexForCharacter(at: NSMaxRange(line))
        var fragments: [(rect: NSRect, glyphs: NSRange)] = []
        var glyph = start
        while glyph < numberOfGlyphs, glyph < end || fragments.isEmpty {
            var range = NSRange()
            let rect = lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range, withoutAdditionalLayout: true)
            guard range.length > 0 else { break }
            // The row's concealed leading pipe goes with the fragment before it.
            if range.location >= start { fragments.append((rect, range)) }
            glyph = NSMaxRange(range)
        }
        return fragments.isEmpty ? nil : WrappedRow(line: line, grid: grid, wrapping: wrapping, fragments: fragments)
    }

    /// The row's extent, from the top of its cells to the bottom of the deepest.
    func bounds(of row: WrappedRow) -> NSRect {
        let top = row.fragments.map(\.rect.minY).min() ?? 0
        let bottom = row.fragments.map(\.rect.maxY).max() ?? 0
        let left = row.fragments.map(\.rect.minX).min() ?? 0
        let right = row.fragments.map(\.rect.maxX).max() ?? 0
        return NSRect(x: left, y: top - row.wrapping.verticalPadding, width: right - left,
                      height: bottom - top + 2 * row.wrapping.verticalPadding)
    }

    /// The wrapping rows near a glyph TextKit found: its own, and the rows on
    /// either side, as the search can land a row off.
    private func wrappedRows(around glyph: Int) -> [WrappedRow] {
        guard let storage = textStorage, glyph < numberOfGlyphs else { return [] }
        let text = Self.text(of: storage)
        let character = characterIndexForGlyph(at: glyph)
        let line = text.lineRange(for: NSRange(location: min(character, max(0, text.length - 1)), length: 0))
        var rows: [WrappedRow] = []
        if line.location > 0, let before = wrappedRow(atCharacter: overDelimiter(from: line.location - 1, in: text, forward: false)) {
            rows.append(before)
        }
        if let own = wrappedRow(atCharacter: line.location) { rows.append(own) }
        if NSMaxRange(line) < text.length, let after = wrappedRow(atCharacter: overDelimiter(from: NSMaxRange(line), in: text, forward: true)) {
            rows.append(after)
        }
        return rows
    }

    /// The line a character is on, or past it when that is a table's hidden
    /// `| --- |` row: the header and the first row are neighbours on the
    /// page, and a click low in the header, found by TextKit in the row
    /// below, put the caret there.
    private func overDelimiter(from index: Int, in text: NSString, forward: Bool) -> Int {
        // Hidden, the delimiter row carries no grid: the parse says what it is.
        guard let storage = textStorage as? MarkdownTextStorage, index >= 0, index < text.length,
              case .tableDelimiter? = storage.structure.info(forLine: storage.line(at: index))?.kind
        else { return index }
        let line = text.lineRange(for: NSRange(location: index, length: 0))
        if forward { return min(NSMaxRange(line), max(0, text.length - 1)) }
        return max(0, line.location - 1)
    }

    override func glyphRange(forBoundingRect bounds: NSRect, in container: NSTextContainer) -> NSRange {
        widened(super.glyphRange(forBoundingRect: bounds, in: container), toRowsIn: bounds, of: container)
    }

    override func glyphRange(forBoundingRectWithoutAdditionalLayout bounds: NSRect, in container: NSTextContainer) -> NSRange {
        widened(super.glyphRange(forBoundingRectWithoutAdditionalLayout: bounds, in: container), toRowsIn: bounds, of: container)
    }

    /// Widens a range to the whole of each wrapping row in the rect: the
    /// search stops at the first fragment past it, where a row's next cell
    /// goes back up, and finds nothing in a row's padding, where no line is.
    private func widened(_ range: NSRange, toRowsIn bounds: NSRect, of container: NSTextContainer) -> NSRange {
        guard textStorage?.length ?? 0 > 0, numberOfGlyphs > 0 else { return range }
        var lower = range.location, upper = NSMaxRange(range)
        var probes = range.length > 0 ? [range.location, NSMaxRange(range) - 1] : []
        for y in [bounds.minY, bounds.maxY] {
            probes.append(super.glyphIndex(for: NSPoint(x: bounds.minX, y: y), in: container, fractionOfDistanceThroughGlyph: nil))
        }
        if range.length == 0 { lower = numberOfGlyphs; upper = 0 }
        for glyph in probes {
            for row in wrappedRows(around: glyph) where self.bounds(of: row).intersects(bounds) {
                lower = min(lower, row.fragments.first?.glyphs.location ?? lower)
                upper = max(upper, row.fragments.last.map { NSMaxRange($0.glyphs) } ?? upper)
            }
        }
        guard lower < upper else { return range }
        return NSRange(location: lower, length: upper - lower)
    }

    override func glyphIndex(
        for point: NSPoint, in container: NSTextContainer, fractionOfDistanceThroughGlyph fraction: UnsafeMutablePointer<CGFloat>?
    ) -> Int {
        let found = super.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: fraction)
        guard let row = wrappedRows(around: found).first(where: { self.bounds(of: $0).insetBy(dx: -0.5, dy: 0).minY <= point.y && point.y < self.bounds(of: $0).maxY })
        else { return found }
        return glyphIndex(for: point, in: row, fraction: fraction)
    }

    override func characterIndex(
        for point: NSPoint, in container: NSTextContainer, fractionOfDistanceBetweenInsertionPoints fraction: UnsafeMutablePointer<CGFloat>?
    ) -> Int {
        let found = super.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: fraction)
        let glyph = glyphIndexForCharacter(at: found)
        guard let row = wrappedRows(around: glyph).first(where: { self.bounds(of: $0).minY <= point.y && point.y < self.bounds(of: $0).maxY })
        else { return found }
        fraction?.pointee = 0
        return insertionIndex(for: point, in: row)
    }

    /// Where a click puts the caret in a wrapping row: at the nearest edge of
    /// a letter in the cell's line under it. A click past a line's end lands
    /// after its last letter, not after the space it wraps at, which is the
    /// start of the next line, nor after the row's closing `|`.
    func insertionIndex(for point: NSPoint, in row: WrappedRow) -> Int {
        guard let (fragment, cell) = cellLine(at: point, in: row) else { return row.line.location }
        let text = Self.text(of: textStorage!)
        var best: (distance: CGFloat, index: Int)?
        for glyph in fragment.glyphs.location..<NSMaxRange(fragment.glyphs) {
            let character = characterIndexForGlyph(at: glyph)
            guard NSLocationInRange(character, cell), !isConcealed(glyph: glyph),
                  !propertyForGlyph(at: glyph).contains(.controlCharacter),
                  !CharacterSet.whitespaces.contains(Unicode.Scalar(text.character(at: character)) ?? " ")
            else { continue }
            let left = fragment.rect.minX + location(forGlyphAt: glyph).x
            let right = left + advance(ofGlyph: glyph)
            for (x, index) in [(left, character), (right, character + 1)] where best == nil || abs(point.x - x) < best!.distance {
                best = (abs(point.x - x), index)
            }
        }
        if let best { return best.index }
        // A line with no letters, as an empty cell: where its text starts.
        return cell.location
    }

    /// The line of a cell under a point, and the cell's text in the document:
    /// the cell by the column the point is in, then its line, the last one
    /// below them all.
    private func cellLine(at point: NSPoint, in row: WrappedRow) -> (fragment: (rect: NSRect, glyphs: NSRange), cell: NSRange)? {
        let byColumn = Dictionary(grouping: row.fragments) { $0.rect.minX }
        guard let column = byColumn.keys.min(by: { abs(distance(point.x, $0, byColumn[$0]?.first?.rect.width ?? 0)) < abs(distance(point.x, $1, byColumn[$1]?.first?.rect.width ?? 0)) }),
              let lines = byColumn[column]?.sorted(by: { $0.rect.minY < $1.rect.minY }),
              let fragment = lines.first(where: { point.y < $0.rect.maxY }) ?? lines.last
        else { return nil }
        let number = byColumn.keys.sorted().firstIndex(of: column) ?? 0
        guard number < row.wrapping.cells.count else { return nil }
        let cell = row.wrapping.cells[number]
        return (fragment, NSRange(location: row.line.location + cell.location, length: cell.length))
    }

    /// The glyph under a point in a wrapping row: the cell by the column the
    /// point is in, then its line, then the glyph along it. Below a cell's
    /// last line, the end of the cell.
    private func glyphIndex(for point: NSPoint, in row: WrappedRow, fraction: UnsafeMutablePointer<CGFloat>?) -> Int {
        guard let (fragment, cell) = cellLine(at: point, in: row) else { return 0 }
        var best = fragment.glyphs.location
        var bestFraction: CGFloat = 0
        // The nearest glyph of the cell's text that is drawn: concealed ones
        // take no room, and the pipe and line end after the last cell are
        // not in it.
        for glyph in fragment.glyphs.location..<NSMaxRange(fragment.glyphs)
        where !isConcealed(glyph: glyph) && NSLocationInRange(characterIndexForGlyph(at: glyph), cell) {
            let start = fragment.rect.minX + location(forGlyphAt: glyph).x
            let next = glyph + 1 < NSMaxRange(fragment.glyphs) ? fragment.rect.minX + location(forGlyphAt: glyph + 1).x : start
            let width = max(0, next - start)
            best = glyph
            if point.x < start + width || width == 0 && point.x < start {
                bestFraction = width > 0 ? max(0, min(1, (point.x - start) / width)) : 0
                break
            }
            bestFraction = 1
        }
        fraction?.pointee = bestFraction
        return best
    }

    /// How far a point is from a column: 0 inside it.
    private func distance(_ x: CGFloat, _ left: CGFloat, _ width: CGFloat) -> CGFloat {
        x < left ? left - x : x > left + width ? x - left - width : 0
    }

    /// The caret in a wrapping row comes from where `TableTypesetter` put
    /// the glyphs. TextKit works it out as for a line it laid out itself,
    /// and placed the caret at the end of a cell's word inside its last
    /// letter, at the start of the cell, or at the end of the row before.
    override func rectArray(
        forCharacterRange charRange: NSRange, withinSelectedCharacterRange selCharRange: NSRange,
        in container: NSTextContainer, rectCount: UnsafeMutablePointer<Int>
    ) -> NSRectArray? {
        let rects = super.rectArray(forCharacterRange: charRange, withinSelectedCharacterRange: selCharRange, in: container, rectCount: rectCount)
        guard charRange.length == 0, var caret = caretRect(at: charRange.location) else { return rects }
        if let rects, rectCount.pointee > 0 { caret.size.width = rects[0].width }
        Self.caretBuffer.pointee = caret
        rectCount.pointee = 1
        return Self.caretBuffer
    }

    /// Handed to AppKit, which copies the rect out before asking again.
    nonisolated(unsafe) private static let caretBuffer = UnsafeMutablePointer<NSRect>.allocate(capacity: 1)

    /// Where the caret goes before a character in a wrapping row: before its
    /// glyph when that is drawn, else just after the last drawn glyph before
    /// it in its cell, so the end of a cell's text is after its last letter
    /// and not over in the next cell, where the hidden ` | ` between them is.
    /// Nil outside wrapping rows.
    func caretRect(at index: Int) -> NSRect? {
        guard let row = wrappedRow(atCharacter: index), let first = row.fragments.first, let last = row.fragments.last else { return nil }
        let offset = index - row.line.location
        // The cell the character is in or ends, the first when it is before them all.
        let cell = row.wrapping.cells.last { $0.location <= offset } ?? row.wrapping.cells.first
        guard let cell else { return nil }
        let cellStart = row.line.location + cell.location, cellEnd = cellStart + cell.length
        let rowGlyphs = NSRange(location: first.glyphs.location, length: NSMaxRange(last.glyphs) - first.glyphs.location)

        func fragment(of glyph: Int) -> NSRect? {
            row.fragments.first { NSLocationInRange(glyph, $0.glyphs) }?.rect
        }
        func isDrawn(_ glyph: Int) -> Bool {
            NSLocationInRange(glyph, rowGlyphs) && !isConcealed(glyph: glyph)
                && !propertyForGlyph(at: glyph).contains(.controlCharacter)
        }
        func caret(at x: CGFloat, in fragment: NSRect) -> NSRect {
            NSRect(x: fragment.minX + x, y: fragment.minY, width: 1, height: fragment.height)
        }

        if index < cellEnd, index >= cellStart {
            let glyph = glyphIndexForCharacter(at: index)
            if isDrawn(glyph), let rect = fragment(of: glyph) { return caret(at: location(forGlyphAt: glyph).x, in: rect) }
        }
        // After the last drawn glyph before it in its cell.
        var character = min(index, cellEnd) - 1
        while character >= cellStart {
            let glyph = glyphIndexForCharacter(at: character)
            if isDrawn(glyph), let rect = fragment(of: glyph) {
                return caret(at: location(forGlyphAt: glyph).x + advance(ofGlyph: glyph), in: rect)
            }
            character -= 1
        }
        // An empty cell, or the caret before all its text: where it starts.
        character = max(index, cellStart)
        while character < cellEnd {
            let glyph = glyphIndexForCharacter(at: character)
            if isDrawn(glyph), let rect = fragment(of: glyph) { return caret(at: location(forGlyphAt: glyph).x, in: rect) }
            character += 1
        }
        let glyph = glyphIndexForCharacter(at: min(cellStart, NSMaxRange(row.line) - 1))
        guard let rect = fragment(of: glyph) else { return nil }
        return caret(at: location(forGlyphAt: glyph).x, in: rect)
    }

    /// The rects of a run of glyphs in a wrapping row, one per cell line it
    /// is on, around the glyphs that are drawn there, in container coordinates.
    func inlineCodeRects(for glyphs: NSRange, in row: WrappedRow) -> [NSRect] {
        row.fragments.compactMap { fragment in
            let overlap = NSIntersectionRange(glyphs, fragment.glyphs)
            var left = CGFloat.infinity, right = -CGFloat.infinity
            for glyph in overlap.location..<NSMaxRange(overlap)
            where !isConcealed(glyph: glyph) && !propertyForGlyph(at: glyph).contains(.controlCharacter) {
                let x = location(forGlyphAt: glyph).x
                left = min(left, x)
                right = max(right, x + advance(ofGlyph: glyph))
            }
            guard left < right else { return nil }
            return NSRect(x: fragment.rect.minX + left, y: fragment.rect.minY, width: right - left, height: fragment.rect.height)
        }
    }

    /// A glyph's width as `TableTypesetter` laid it out.
    private func advance(ofGlyph glyph: Int) -> CGFloat {
        guard let storage = textStorage else { return 0 }
        let character = characterIndexForGlyph(at: glyph)
        let font = storage.attribute(.font, at: character, effectiveRange: nil) as? NSFont ?? .systemFont(ofSize: NSFont.systemFontSize)
        let kern = storage.attribute(.kern, at: character, effectiveRange: nil) as? CGFloat ?? 0
        return font.advancement(forCGGlyph: cgGlyph(at: glyph)).width + kern
    }

    struct TableRowLayout {
        var line: NSRange
        var bounds: NSRect
        var grid: TableGrid
    }

    /// A table row's bounds in container coordinates, whether wrapped or single-line.
    func tableRowLayout(atCharacter index: Int) -> TableRowLayout? {
        guard let storage = textStorage, index >= 0, index < storage.length else { return nil }
        let line = Self.text(of: storage).lineRange(for: NSRange(location: index, length: 0))
        guard let grid = storage.attribute(.mdTableRow, at: line.location, effectiveRange: nil) as? TableGrid else { return nil }
        if let wrapped = wrappedRow(atCharacter: line.location) {
            return TableRowLayout(line: line, bounds: bounds(of: wrapped), grid: grid)
        }
        guard !grid.isDelimiter else { return nil }
        let glyph = glyphIndexForCharacter(at: line.location)
        guard glyph < numberOfGlyphs else { return nil }
        let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let left = (textContainers.first?.lineFragmentPadding ?? 0) + grid.indent
        let rect = NSRect(x: left, y: fragment.minY, width: grid.edges.last ?? 0, height: grid.height)
        return TableRowLayout(line: line, bounds: rect, grid: grid)
    }

    /// The visible table row immediately above `row` in the same table, if any.
    func previousTableRow(before row: TableRowLayout) -> TableRowLayout? {
        guard let storage = textStorage, row.line.location > 0 else { return nil }
        let text = Self.text(of: storage)
        let index = overDelimiter(from: row.line.location - 1, in: text, forward: false)
        guard index < row.line.location else { return nil }
        return tableRowLayout(atCharacter: index)
    }

    /// The table row whose vertical bounds strictly cross `y` in container
    /// coordinates, if any.
    func tableRow(crossing y: CGFloat, in container: NSTextContainer) -> TableRowLayout? {
        tableRow(near: y, in: container) { $0.bounds.minY < y && y < $0.bounds.maxY }
    }

    /// A non-final table row whose bottom edge sits at `y` in container
    /// coordinates, so printing can close its border at a page break.
    func tableRow(endingAt y: CGFloat, in container: NSTextContainer) -> TableRowLayout? {
        tableRow(near: y, in: container) { !$0.grid.isLast && abs($0.bounds.maxY - y) < 1 }
    }

    private func tableRow(near y: CGFloat, in container: NSTextContainer, matching predicate: (TableRowLayout) -> Bool) -> TableRowLayout? {
        guard let storage = textStorage, storage.length > 0, numberOfGlyphs > 0 else { return nil }
        let text = Self.text(of: storage)
        let glyph = super.glyphIndex(for: NSPoint(x: 0, y: max(0, y)), in: container, fractionOfDistanceThroughGlyph: nil)
        guard glyph < numberOfGlyphs else { return nil }
        let character = min(characterIndexForGlyph(at: glyph), storage.length - 1)
        let startLine = text.lineRange(for: NSRange(location: character, length: 0))

        var seedLines: [NSRange] = [startLine]
        if startLine.location > 0 {
            seedLines.append(text.lineRange(for: NSRange(location: startLine.location - 1, length: 0)))
        }
        if NSMaxRange(startLine) < storage.length {
            seedLines.append(text.lineRange(for: NSRange(location: NSMaxRange(startLine), length: 0)))
        }
        guard let tableSeed = seedLines.first(where: { storage.attribute(.mdTableRow, at: $0.location, effectiveRange: nil) != nil })
        else { return nil }

        var line = tableSeed
        while line.location > 0 {
            let prevIndex = overDelimiter(from: line.location - 1, in: text, forward: false)
            let prev = text.lineRange(for: NSRange(location: prevIndex, length: 0))
            guard prev.location < line.location,
                  storage.attribute(.mdTableRow, at: prev.location, effectiveRange: nil) != nil
            else { break }
            line = prev
        }
        while line.location < storage.length {
            if let layout = tableRowLayout(atCharacter: line.location) {
                if predicate(layout) { return layout }
                if layout.bounds.minY > y + 1 { break }
            }
            guard NSMaxRange(line) < storage.length else { break }
            let nextIndex = overDelimiter(from: NSMaxRange(line), in: text, forward: true)
            let next = text.lineRange(for: NSRange(location: nextIndex, length: 0))
            guard next.location > line.location,
                  storage.attribute(.mdTableRow, at: next.location, effectiveRange: nil) != nil
            else { break }
            line = next
        }
        return nil
    }
}

extension MarkdownLayoutManager {
    /// Marker kinds that hang into the margin when revealed: a quote's `>`,
    /// which sits beside the quote bar. Everything else, a heading's `## `
    /// included, makes room in the line and the text glides over for it.
    private static let hangingKinds: Set<Int> = [MarkerKind.quote.rawValue]

    /// The revealed quote markers a line starts with, when the line starts
    /// here; nil if it has none.
    fileprivate func hangingMarkers(at location: Int, in storage: NSTextStorage) -> NSRange? {
        let text = Self.text(of: storage)
        guard location < storage.length, location == 0 || text.character(at: location - 1) == 0x0A else { return nil }
        var end = location
        // Markers are short; this bounds the walk on a malformed line.
        let limit = min(storage.length, location + 16)
        // Asked one attribute at a time: this runs for every line fragment
        // laid out, and all of a character's attributes bridged to a Swift
        // dictionary each time were a few percent of laying out a document.
        while end < limit {
            guard let kind = storage.attribute(.mdMarker, at: end, effectiveRange: nil) as? Int, Self.hangingKinds.contains(kind),
                  storage.attribute(.mdConcealed, at: end, effectiveRange: nil) == nil, text.character(at: end) != 0x0A
            else { break }
            end += 1
        }
        return end > location ? NSRange(location: location, length: end - location) : nil
    }
}

extension MarkdownLayoutManager: NSLayoutManagerDelegate {
    /// Concealed markup opening a line is a control glyph, laid out with no width.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt characterIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        // Real control characters, a concealed line end among them, do what
        // they always do.
        guard let storage = layoutManager.textStorage, characterIndex < storage.length,
              storage.attribute(.mdConcealed, at: characterIndex, effectiveRange: nil) != nil,
              !Self.isControl(Self.text(of: storage).character(at: characterIndex))
        else { return action }
        return .zeroAdvancement
    }

    /// The view's horizontal inset; layout runs on the main thread.
    private func inset(of textView: NSTextView?) -> CGFloat {
        guard let textView else { return 0 }
        return MainActor.assumeIsolated { textView.textContainerInset.width }
    }

    /// A revealed quote's `> ` hangs into the margin beside the quote bar,
    /// so the quoted text stays where it sat while the marker was hidden;
    /// a tall inline formula grows only its own visual line.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard let storage = textStorage, glyphRange.length > 0 else { return false }
        var changed = false
        let start = characterIndexForGlyph(at: glyphRange.location)
        if let markers = hangingMarkers(at: start, in: storage) {
            let width = storage.attributedSubstring(from: markers).size().width
            // Only as far as the margin goes: a narrow window has little to spare.
            let margin = lineFragmentRect.pointee.minX + inset(of: firstTextView)
            let shift = min(width, max(0, margin))
            if shift > 0 {
                lineFragmentRect.pointee.origin.x -= shift
                lineFragmentUsedRect.pointee.origin.x -= shift
                changed = true
            }
        }
        let characters = characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        if characters.length > 0, NSMaxRange(characters) <= storage.length {
            var maxAscent: CGFloat = 0
            var maxDescent: CGFloat = 0
            storage.enumerateAttribute(.mdMath, in: characters, options: .longestEffectiveRangeNotRequired) { value, _, _ in
                guard let math = value as? InlineImage else { return }
                maxAscent = max(maxAscent, math.size.height - math.descent)
                maxDescent = max(maxDescent, math.descent)
            }
            if maxAscent > 0 || maxDescent > 0 {
                let extraTop = max(0, ceil(maxAscent - baselineOffset.pointee))
                let below = lineFragmentRect.pointee.height - baselineOffset.pointee
                let extraBottom = max(0, ceil(maxDescent - below))
                if extraTop > 0 || extraBottom > 0 {
                    baselineOffset.pointee += extraTop
                    lineFragmentRect.pointee.size.height += extraTop + extraBottom
                    lineFragmentUsedRect.pointee.size.height += extraTop + extraBottom
                    changed = true
                }
            }
        }
        return changed
    }

    /// Concealed markers produce no glyphs, so `**bold**` reads as bold — while
    /// the characters are still there for the caret, selection and undo.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard let storage = textStorage, storage.length > 0 else { return 0 }

        var newProperties = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length))
        var newGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length))
        var changed = false
        // Attributes come in runs, so each is looked up once per run rather
        // than once per glyph: this runs for every glyph laid out.
        let length = storage.length
        var concealed = AttributeRun(key: .mdConcealed)
        var emojis = AttributeRun(key: .mdEmoji)
        var markers = AttributeRun(key: .mdMarker)

        for offset in 0..<glyphRange.length {
            let characterIndex = characterIndexes[offset]
            guard characterIndex < length else { continue }

            if concealed.value(at: characterIndex, in: storage) != nil {
                // Opening a line, a null glyph is laid out with the line
                // before, and the line laid out from its own start took it
                // back: a control glyph of no width stays on its line.
                // Table rows aside, which `TableTypesetter` lays out itself,
                // and lines hidden whole, line end and all, which still go
                // with the line before as they always have.
                let text = Self.text(of: storage)
                let opensLine = characterIndex == 0 || text.character(at: characterIndex - 1) == 0x0A
                newProperties[offset] = opensLine && Self.keepsOnItsLine(concealedAt: characterIndex, in: text, storage: storage)
                    ? .controlCharacter : .null
                changed = true
                continue
            }

            if let emoji = emojis.value(at: characterIndex, in: storage) as? String,
               let substitute = glyph(for: emoji, in: font) {
                newGlyphs[offset] = substitute
                // The colon has no glyph in the emoji font, so it arrives
                // flagged null; the substitute must be drawn.
                newProperties[offset] = []
                changed = true
                continue
            }

            guard let raw = markers.value(at: characterIndex, in: storage) as? Int,
                  let kind = MarkerKind(rawValue: raw)
            else { continue }

            // `-` becomes a bullet, `[x]` becomes a checkbox: the source stays
            // exactly as typed, only the glyphs change.
            // Fallbacks matter: not every font carries every box character.
            let candidates: [String] = switch kind {
            case .listBullet: isBulletCharacter(Self.text(of: storage), at: characterIndex) ? ["•"] : []
            case .taskChecked: ["☑", "✓", "•"]
            case .taskUnchecked: ["☐", "□", "▫", "◦"]
            default: []
            }
            if let substitute = candidates.lazy.compactMap({ self.glyph(for: $0, in: font) }).first {
                newGlyphs[offset] = substitute
                changed = true
            }
        }

        guard changed, newGlyphs.count == glyphRange.length, newProperties.count == glyphRange.length else {
            return 0
        }
        layoutManager.setGlyphs(
            &newGlyphs,
            properties: &newProperties,
            characterIndexes: characterIndexes,
            font: font,
            forGlyphRange: glyphRange
        )
        return glyphRange.length
    }

    /// Whether concealed markup opening a line stays on that line as a
    /// control glyph of no width, rather than a null glyph that goes with
    /// the line before.
    static func keepsOnItsLine(concealedAt index: Int, in text: NSString, storage: NSTextStorage) -> Bool {
        !isControl(text.character(at: index))
            && storage.attribute(.mdTableRow, at: index, effectiveRange: nil) == nil
            && !isHiddenWhole(lineAt: index, in: text, storage: storage)
    }

    /// Whether a line's end is concealed with the rest of it, so it shows
    /// as no line at all.
    private static func isHiddenWhole(lineAt index: Int, in text: NSString, storage: NSTextStorage) -> Bool {
        var contentsEnd = 0
        var end = 0
        text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: index, length: 0))
        guard end == contentsEnd else { return storage.attribute(.mdConcealed, at: contentsEnd, effectiveRange: nil) != nil }
        // The last line, with no end: hidden whole when all of it is.
        var run = NSRange()
        let line = NSRange(location: index, length: contentsEnd - index)
        guard storage.attribute(.mdConcealed, at: index, longestEffectiveRange: &run, in: line) != nil else { return false }
        return NSMaxRange(run) >= contentsEnd
    }

    private static func isControl(_ unit: unichar) -> Bool {
        unit < 0x20 || unit == 0x7F || unit == 0x85 || unit == 0x2028 || unit == 0x2029
    }

    private func isBulletCharacter(_ text: NSString, at index: Int) -> Bool {
        let character = text.character(at: index)
        return character == UInt16(UnicodeScalar("-").value)
            || character == UInt16(UnicodeScalar("*").value)
            || character == UInt16(UnicodeScalar("+").value)
    }
}

/// One attribute's value over the run holding the last index asked about.
private struct AttributeRun {
    let key: NSAttributedString.Key
    private var range = NSRange(location: NSNotFound, length: 0)
    private var current: Any?

    init(key: NSAttributedString.Key) {
        self.key = key
    }

    mutating func value(at index: Int, in storage: NSTextStorage) -> Any? {
        if !NSLocationInRange(index, range) {
            current = storage.attribute(key, at: index, effectiveRange: &range)
        }
        return current
    }
}
