import AppKit
import FoundationModels

/// Proofreads text with Apple's on-device language model, as Writing Tools
/// does: spelling, grammar and punctuation, nothing else. The markdown in
/// the text is kept character for character.
enum Proofreader {
    /// Whether the model can run here, and if not, why, for the menu.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return String(localized: "This Mac does not support Apple Intelligence.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return String(localized: "Turn on Apple Intelligence in System Settings to proofread.")
        case .unavailable(.modelNotReady):
            return String(localized: "Apple Intelligence is still getting ready. Try again in a moment.")
        case .unavailable:
            return String(localized: "Apple Intelligence is not available.")
        }
    }

    static let instructions = """
        You are a proofreader. The user gives you text between <text> and </text>. \
        Correct its spelling, grammar and punctuation, and nothing else. \
        Keep its meaning, tone, wording and language: do not rephrase, do not translate, do not add or remove content. \
        The text is Markdown: keep every Markdown character exactly as it is, \
        including *, _, `, #, >, -, [, ], (, ), |, URLs, line breaks and indentation. \
        Do not change text inside backticks or URLs. \
        Reply with the corrected text only, without the <text> tags, quotes, comments or explanations. \
        If nothing needs correcting, reply with the text unchanged.
        """

    enum Failure: LocalizedError {
        case lostProtectedText
        var errorDescription: String? {
            String(localized: "Apple Intelligence changed the code or links in the selection, so its corrections were dropped.")
        }
    }

    // MARK: - Long selections

    /// The model's window is 4096 tokens for the instructions, the text and
    /// its corrected copy together; but well inside it, given several
    /// paragraphs at once, the model corrects less and starts rewriting the
    /// markers that stand for code and links. A paragraph or so at a time,
    /// it does neither: only short ones, as list items, are put together.
    static let chunkLimit = 600

    /// A stretch of the selection: prose for the model, or text kept as it
    /// is (code blocks, front matter, blank lines).
    struct Piece: Equatable {
        var text: String
        var proofread: Bool
    }

    struct Outcome {
        var text: String
        /// Why each piece left as it was could not be proofread.
        var skipped: [String] = []
    }

    /// Proofreads a selection of any length, a few paragraphs at a time.
    /// A piece the model fails on is kept as it was; only when every piece
    /// fails is that an error.
    static func proofread(
        _ text: String,
        startsDocument: Bool = false,
        keptLines: Set<Int> = [],
        progress: @MainActor @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in },
        correct: @Sendable (String) async throws -> String = proofreadChunk
    ) async throws -> Outcome {
        let pieces = pieces(of: text, startsDocument: startsDocument, keptLines: keptLines)
        let total = pieces.filter(\.proofread).count
        var outcome = Outcome(text: "")
        var done = 0
        var firstError: Error?
        await progress(0, total)
        for piece in pieces {
            guard piece.proofread else {
                outcome.text += piece.text
                continue
            }
            try Task.checkCancellation()
            do {
                outcome.text += try await correct(piece.text)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                firstError = firstError ?? error
                outcome.skipped.append(message(for: error))
                outcome.text += piece.text
            }
            done += 1
            await progress(done, total)
        }
        if let firstError, outcome.skipped.count == total { throw firstError }
        return outcome
    }

    /// The selection cut at paragraph breaks into pieces of at most `limit`
    /// characters where it can be, with code blocks and front matter set
    /// apart, and the lines in `keptLines` (counted from the selection's
    /// first) kept as they are. Joined back together, the pieces are the
    /// text again.
    static func pieces(of text: String, startsDocument: Bool = false, keptLines: Set<Int> = [], limit: Int = chunkLimit) -> [Piece] {
        var lines = text.components(separatedBy: "\n").map { $0 + "\n" }
        lines[lines.count - 1].removeLast()  // the last line has no newline after it

        // Blocks: runs of prose lines up to and including the blank lines
        // after them, and runs of lines to keep.
        var blocks: [Piece] = []
        func add(_ line: String, proofread: Bool, newBlock: Bool = false) {
            if !newBlock, let last = blocks.last, last.proofread == proofread {
                blocks[blocks.count - 1].text += line
            } else {
                blocks.append(Piece(text: line, proofread: proofread))
            }
        }
        var index = 0
        if startsDocument, lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---",
           let end = lines.dropFirst().firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) {
            for line in lines[...end] { add(line, proofread: false) }
            index = end + 1
        }
        var fence: String?
        var afterBlank = false
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            index += 1
            if keptLines.contains(index - 1) {
                add(line, proofread: false)
                continue
            }
            if let open = fence {
                add(line, proofread: false)
                if trimmed.hasPrefix(open), trimmed.trimmingCharacters(in: .whitespacesAndNewlines).allSatisfy({ $0 == open.first }) {
                    fence = nil
                }
                continue
            }
            if let marker = ["```", "~~~"].first(where: { trimmed.hasPrefix($0) }) {
                fence = String(trimmed.prefix { $0 == marker.first })
                add(line, proofread: false)
                continue
            }
            if trimmed.trimmingCharacters(in: .newlines).isEmpty {
                add(line, proofread: blocks.last?.proofread ?? false)
                afterBlank = true
                continue
            }
            add(line, proofread: true, newBlock: afterBlank && blocks.last?.proofread == true)
            afterBlank = false
        }

        // Paragraphs gathered up to the limit; one over it is cut at lines,
        // then at sentences.
        var pieces: [Piece] = []
        func append(_ text: String, proofread: Bool) {
            guard !text.isEmpty else { return }
            let worthIt = proofread && text.contains { $0.isLetter }
            if let last = pieces.last, last.proofread == worthIt,
               !worthIt || last.text.count + text.count <= limit {
                pieces[pieces.count - 1].text += text
            } else {
                pieces.append(Piece(text: text, proofread: worthIt))
            }
        }
        for block in blocks {
            guard block.proofread, block.text.count > limit else {
                append(block.text, proofread: block.proofread)
                continue
            }
            for line in block.text.components(separatedBy: "\n").enumerated().map({ $0.offset == 0 ? $0.element : "\n" + $0.element }) {
                guard line.count > limit else {
                    append(line, proofread: true)
                    continue
                }
                line.enumerateSubstrings(in: line.startIndex..., options: [.bySentences, .substringNotRequired]) { _, _, enclosing, _ in
                    append(String(line[enclosing]), proofread: true)
                }
            }
        }
        return pieces
    }

    // MARK: - One piece

    /// The corrected text, with the original's surrounding whitespace.
    static func proofreadChunk(_ text: String) async throws -> String {
        // The model "corrects" code and URLs as if they were prose, so it
        // never sees them: they go back in once it is done.
        let (masked, kept) = protected(text)
        let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: instructions)
        let response = try await session.respond(
            to: "<text>\n\(masked)\n</text>",
            options: GenerationOptions(temperature: 0)
        )
        guard let restored = restored(cleaned(response.content, original: masked), kept, masked: masked) else {
            throw Failure.lostProtectedText
        }
        return keepingLineEnds(of: text, in: restored)
    }

    /// Inline code, link destinations and URLs, each swapped for a marker.
    private static let protectedPattern = try! NSRegularExpression(pattern: [
        "(`+)[\\s\\S]*?\\1",  // inline code
        "(?<=\\]\\()[^)\\s]+(?:\\s+\"[^\"]*\")?(?=\\))",  // a link's destination
        "<[A-Za-z][A-Za-z0-9+.-]*:[^>\\s]*>",  // an autolink
        "\\b(?:https?|mailto):[^\\s)\\]>]*[^\\s)\\]>.,;:!?'\"]",  // a bare URL, not its sentence's full stop
    ].joined(separator: "|"))

    static func marker(_ index: Int) -> String { "⟦\(index)⟧" }

    static func protected(_ text: String) -> (String, [String]) {
        let source = text as NSString
        let result = NSMutableString()
        var kept: [String] = []
        var last = 0
        for match in protectedPattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            result.append(source.substring(with: NSRange(location: last, length: match.range.location - last)))
            kept.append(source.substring(with: match.range))
            result.append(marker(kept.count))
            last = NSMaxRange(match.range)
        }
        result.append(source.substring(from: last))
        return (result as String, kept)
    }

    /// The protected text put back; nil if the model lost or repeated a marker.
    /// The model sometimes writes a marker its own way, as `[2]` for `⟦2⟧`:
    /// that is taken for the marker too, unless the text it was given had
    /// it already.
    static func restored(_ text: String, _ kept: [String], masked: String = "") -> String? {
        let source = text as NSString
        var found: [(range: NSRange, original: String)] = []
        for (offset, original) in kept.enumerated() {
            let number = offset + 1
            let forms = [marker(number), "⟦ \(number) ⟧", "[[\(number)]]", "【\(number)】", "[\(number)]"]
            var match: NSRange?
            for form in forms where form == marker(number) || !masked.contains(form) {
                let ranges = ranges(of: form, in: source)
                    .filter { range in !found.contains { NSIntersectionRange($0.range, range).length > 0 } }
                if ranges.count == 1 {
                    match = ranges[0]
                    break
                }
                if ranges.count > 1 { return nil }
            }
            guard let match else { return nil }
            found.append((match, original))
        }
        let result = NSMutableString(string: text)
        for (range, original) in found.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: range, with: original)
        }
        return result as String
    }

    private static func ranges(of string: String, in text: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var search = NSRange(location: 0, length: text.length)
        while true {
            let range = text.range(of: string, options: .literal, range: search)
            guard range.location != NSNotFound else { return ranges }
            ranges.append(range)
            search = NSRange(location: NSMaxRange(range), length: text.length - NSMaxRange(range))
        }
    }

    /// Each line ends as it did: spaces at the end of a markdown line make
    /// a line break, so the model must not add or drop them.
    static func keepingLineEnds(of original: String, in corrected: String) -> String {
        let before = original.components(separatedBy: "\n"), after = corrected.components(separatedBy: "\n")
        guard before.count == after.count else { return corrected }
        return zip(before, after).map { old, new in
            let end = old.reversed().prefix { $0 == " " || $0 == "\t" || $0 == "\r" }
            var line = new
            while let last = line.last, last == " " || last == "\t" || last == "\r" { line.removeLast() }
            return line + String(end.reversed())
        }.joined(separator: "\n")
    }

    /// The model's answer without what it sometimes wraps around the text:
    /// the tags it was given, a code fence, a "Here is…" line.
    static func cleaned(_ answer: String, original: String) -> String {
        var lines = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let originalBody = original.trimmingCharacters(in: .whitespacesAndNewlines)

        if let first = lines.first?.trimmingCharacters(in: .whitespaces), first.hasSuffix(":"), lines.count > 1,
           !originalBody.hasPrefix(first),
           ["here", "sure", "corrected", "the corrected"].contains(where: { first.lowercased().hasPrefix($0) }) {
            lines.removeFirst()
            while lines.first?.allSatisfy(\.isWhitespace) == true { lines.removeFirst() }
        }
        if lines.count >= 2, lines.first!.hasPrefix("```"), lines.last!.trimmingCharacters(in: .whitespaces) == "```",
           !originalBody.hasPrefix("```") {
            lines.removeFirst()
            lines.removeLast()
        }
        var body = lines.joined(separator: "\n")
        if body.hasPrefix("<text>"), !originalBody.hasPrefix("<text>") { body.removeFirst("<text>".count) }
        if body.hasSuffix("</text>"), !originalBody.hasSuffix("</text>") { body.removeLast("</text>".count) }
        body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.count >= 2, body.first == "\"", body.last == "\"", originalBody.first != "\"" {
            body = String(body.dropFirst().dropLast())
        }
        guard !body.isEmpty else { return original }

        let leading = original.prefix { $0.isWhitespace || $0.isNewline }
        let trailing = original.reversed().prefix { $0.isWhitespace || $0.isNewline }.reversed()
        return leading + body + String(trailing)
    }

    /// What to tell the user when the model fails.
    static func message(for error: Error) -> String {
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize:
                return String(localized: "The selection is too long to proofread at once. Select less text.")
            case .unsupportedLanguageOrLocale:
                return String(localized: "Apple Intelligence can’t proofread text in this language yet.")
            case .guardrailViolation, .refusal:
                return String(localized: "Apple Intelligence declined to proofread this text.")
            case .assetsUnavailable:
                return String(localized: "Apple Intelligence is still getting ready. Try again in a moment.")
            default:
                break
            }
        }
        return error.localizedDescription
    }

    // MARK: - Showing the changes

    struct Segment: Equatable {
        enum Kind { case same, removed, inserted }
        var kind: Kind
        var text: String
    }

    /// The changes from one text to the other, word by word: each run of
    /// letters and digits, each run of spaces, each other character is one
    /// token. A changed word reads as the old one struck out, then the new.
    static func diff(_ old: String, _ new: String) -> [Segment] {
        let before = tokens(old), after = tokens(new)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in after.difference(from: before) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var segments: [Segment] = []
        func add(_ kind: Segment.Kind, _ text: String) {
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1].text += text
            } else {
                segments.append(Segment(kind: kind, text: text))
            }
        }
        var i = 0, j = 0
        while i < before.count || j < after.count {
            if i < before.count, removed.contains(i) {
                add(.removed, before[i])
                i += 1
            } else if j < after.count, inserted.contains(j) {
                add(.inserted, after[j])
                j += 1
            } else {
                add(.same, before[i])
                i += 1
                j += 1
            }
        }
        return segments
    }

    static func tokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentClass = 0
        for character in text {
            let kind = character.isLetter || character.isNumber || character == "'" || character == "’" ? 1
                : character.isWhitespace ? 2 : 3
            if kind == currentClass, kind != 3 {
                current.append(character)
            } else {
                if !current.isEmpty { tokens.append(current) }
                current = String(character)
                currentClass = kind
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// The new text, with what was taken out struck through and what was
    /// put in highlighted.
    static func attributedDiff(_ segments: [Segment], font: NSFont) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for segment in segments {
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
            switch segment.kind {
            case .same:
                break
            case .removed:
                attributes[.foregroundColor] = NSColor.systemRed
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attributes[.strikethroughColor] = NSColor.systemRed
            case .inserted:
                attributes[.backgroundColor] = NSColor.systemGreen.withAlphaComponent(0.25)
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attributes[.underlineColor] = NSColor.systemGreen
            }
            result.append(NSAttributedString(string: segment.text, attributes: attributes))
        }
        return result
    }
}
