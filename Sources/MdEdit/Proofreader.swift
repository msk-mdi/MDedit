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

    /// The corrected text, with the original's surrounding whitespace.
    static func proofread(_ text: String) async throws -> String {
        // The model "corrects" code and URLs as if they were prose, so it
        // never sees them: they go back in once it is done.
        let (masked, kept) = protected(text)
        let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: instructions)
        let response = try await session.respond(
            to: "<text>\n\(masked)\n</text>",
            options: GenerationOptions(temperature: 0)
        )
        guard let restored = restored(cleaned(response.content, original: masked), kept) else {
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
    static func restored(_ text: String, _ kept: [String]) -> String? {
        var result = text
        for (offset, original) in kept.enumerated() {
            let marker = marker(offset + 1)
            guard result.components(separatedBy: marker).count == 2 else { return nil }
            result = result.replacingOccurrences(of: marker, with: original)
        }
        return result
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
