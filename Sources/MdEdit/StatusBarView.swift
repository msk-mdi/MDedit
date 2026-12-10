import AppKit
import MarkdownKit

/// The bottom bar: counts on the left, document facts on the right.
///
/// A full-width chrome surface rather than a floating pill, so it reads as part
/// of the window frame the way the titlebar does. The counts are a button:
/// clicking them opens the statistics popover.
final class StatusBarView: NSView {
    private let counts = NSButton(title: "", target: nil, action: nil)
    private let goalProgress = NSProgressIndicator()
    private let details = NSTextField(labelWithString: "")
    private let modeSeparator = NSView()
    private let modeButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let lockButton = NSButton()
    private let modeStack = NSStackView()
    /// A plain view rather than a separator box, so it takes the theme's hairline.
    private let separator = NSView()
    private var textColor: NSColor = .secondaryLabelColor
    private var accentColor: NSColor = .controlAccentColor
    private var currentMode: EditorMode = .default
    private var readLocked = true

    /// Asked to show statistics, anchored to the counts.
    var onShowStatistics: ((NSView) -> Void)?
    /// Asked to switch the active tab's view mode.
    var onSelectMode: ((EditorMode) -> Void)?
    /// Asked to toggle Read mode's read-only lock.
    var onToggleReadLock: (() -> Void)?

    /// Exposed for tests inspecting the status bar's mode controls.
    var displayedMode: EditorMode { currentMode }
    var isLockButtonVisible: Bool { !lockButton.isHidden }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        counts.isBordered = false
        counts.font = .systemFont(ofSize: 11)
        counts.target = self
        counts.action = #selector(showStatistics)
        counts.toolTip = String(localized: "Statistics and word goal")
        counts.setAccessibilityLabel(String(localized: "Document statistics"))

        goalProgress.style = .bar
        goalProgress.isIndeterminate = false
        goalProgress.controlSize = .small
        goalProgress.minValue = 0
        goalProgress.isHidden = true

        details.font = .systemFont(ofSize: 11)
        details.alignment = .right

        modeSeparator.wantsLayer = true

        modeButton.isBordered = false
        modeButton.controlSize = .small
        modeButton.font = .systemFont(ofSize: 11)
        (modeButton.cell as? NSPopUpButtonCell)?.arrowPosition = .arrowAtBottom
        for mode in EditorMode.allCases {
            modeButton.addItem(withTitle: mode.title)
            modeButton.lastItem?.tag = mode.menuTag
        }
        modeButton.target = self
        modeButton.action = #selector(modeChosen)
        modeButton.toolTip = String(localized: "View mode (⌘/ to cycle)")
        modeButton.setAccessibilityLabel(String(localized: "View mode"))

        lockButton.isBordered = false
        lockButton.bezelStyle = .accessoryBarAction
        lockButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        lockButton.target = self
        lockButton.action = #selector(toggleLock)
        lockButton.isHidden = true

        modeStack.orientation = .horizontal
        modeStack.alignment = .centerY
        modeStack.spacing = 4
        modeStack.addArrangedSubview(modeButton)
        modeStack.addArrangedSubview(lockButton)

        for view in [counts, goalProgress, details, modeSeparator, modeStack] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        separator.wantsLayer = true
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            counts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            counts.centerYAnchor.constraint(equalTo: centerYAnchor),

            goalProgress.leadingAnchor.constraint(equalTo: counts.trailingAnchor, constant: 8),
            goalProgress.centerYAnchor.constraint(equalTo: centerYAnchor),
            goalProgress.widthAnchor.constraint(equalToConstant: 72),

            modeStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            modeStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            modeSeparator.trailingAnchor.constraint(equalTo: modeStack.leadingAnchor, constant: -10),
            modeSeparator.centerYAnchor.constraint(equalTo: centerYAnchor),
            modeSeparator.widthAnchor.constraint(equalToConstant: 1),
            modeSeparator.heightAnchor.constraint(equalToConstant: 12),

            details.trailingAnchor.constraint(equalTo: modeSeparator.leadingAnchor, constant: -10),
            details.centerYAnchor.constraint(equalTo: centerYAnchor),
            details.leadingAnchor.constraint(greaterThanOrEqualTo: goalProgress.trailingAnchor, constant: 12),

            heightAnchor.constraint(equalToConstant: Metrics.statusBarHeight),
        ])
        updateMode(.default, readLocked: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func applyTheme(_ theme: Theme) {
        textColor = theme.secondaryText
        accentColor = theme.accent
        details.textColor = theme.secondaryText
        counts.attributedTitle = NSAttributedString(string: counts.title, attributes: titleAttributes)
        modeButton.contentTintColor = theme.secondaryText
        lockButton.contentTintColor = readLocked ? accentColor : textColor
        layer?.backgroundColor = theme.canvas.cgColor
        separator.layer?.backgroundColor = theme.hairline.cgColor
        modeSeparator.layer?.backgroundColor = theme.hairline.cgColor
    }

    private var titleAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: textColor]
    }

    /// Where the statistics popover points.
    var statisticsAnchor: NSView { counts }

    @objc private func showStatistics() {
        onShowStatistics?(counts)
    }

    @objc private func modeChosen() {
        guard let tag = modeButton.selectedItem?.tag, let mode = EditorMode(menuTag: tag) else { return }
        onSelectMode?(mode)
    }

    @objc private func toggleLock() {
        onToggleReadLock?()
    }

    func updateMode(_ mode: EditorMode, readLocked: Bool) {
        currentMode = mode
        self.readLocked = readLocked
        modeButton.selectItem(withTag: mode.menuTag)
        lockButton.isHidden = mode != .read
        if readLocked {
            lockButton.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: String(localized: "Read-only (locked)"))
            lockButton.toolTip = String(localized: "Read-only — click to unlock editing")
            lockButton.contentTintColor = accentColor
        } else {
            lockButton.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: String(localized: "Editable (unlocked)"))
            lockButton.toolTip = String(localized: "Editable — click to lock read-only")
            lockButton.contentTintColor = textColor
        }
    }

    func update(statistics: TextStatistics, selection: TextStatistics?, goal: Int?, line: Int, column: Int) {
        let words = statistics.words.formatted()
        var left: String
        if let selection, selection.characters > 0 {
            left = String(localized: "Selected: \(selection.words.formatted()) of \(words) words   Characters: \(selection.characters.formatted())")
        } else if let goal {
            left = String(localized: "Words: \(words) of \(goal.formatted())   Characters: \(statistics.characters.formatted())")
        } else {
            left = String(localized: "Words: \(words)   Characters: \(statistics.characters.formatted())   Lines: \(statistics.lines.formatted())")
        }
        if let goal, statistics.words >= goal { left += "   ✓" }
        counts.attributedTitle = NSAttributedString(string: left, attributes: titleAttributes)
        counts.title = left

        goalProgress.isHidden = goal == nil
        if let goal {
            goalProgress.maxValue = Double(goal)
            goalProgress.doubleValue = Double(min(statistics.words, goal))
        }
        let minutes = statistics.readingMinutes
        details.stringValue = String(localized: "\(max(1, minutes)) min read   ·   Line \(line), Column \(column)")
    }
}

/// Counts for the whole document or the selection, and a word goal.
@MainActor
final class StatisticsViewController: NSViewController {
    private let grid = NSGridView(numberOfColumns: 2, rows: 0)
    private let goalField = NSTextField()
    private var values: [NSTextField] = []
    /// Called with the new goal, or nil to clear it.
    var onSetGoal: ((Int?) -> Void)?

    private static let rows = [
        String(localized: "Words"), String(localized: "Characters"), String(localized: "Without spaces"),
        String(localized: "Paragraphs"), String(localized: "Sentences"), String(localized: "Lines"),
        String(localized: "Reading time"), String(localized: "Speaking time"),
    ]

    override func loadView() {
        grid.rowSpacing = 6
        grid.columnSpacing = 16
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        for title in Self.rows {
            let label = NSTextField(labelWithString: title)
            label.textColor = .secondaryLabelColor
            let value = NSTextField(labelWithString: "")
            value.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            values.append(value)
            grid.addRow(with: [label, value])
        }
        goalField.placeholderString = String(localized: "None")
        goalField.formatter = {
            let formatter = NumberFormatter()
            formatter.minimum = 0
            formatter.maximum = 10_000_000
            formatter.allowsFloats = false
            return formatter
        }()
        goalField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        goalField.target = self
        goalField.action = #selector(goalChanged)
        let goalLabel = NSTextField(labelWithString: String(localized: "Word goal"))
        goalLabel.textColor = .secondaryLabelColor
        grid.addRow(with: [goalLabel, goalField])
        grid.row(at: grid.numberOfRows - 1).topPadding = 8

        let container = NSView()
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            grid.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
        ])
        view = container
    }

    func show(_ statistics: TextStatistics, isSelection: Bool, goal: Int?) {
        loadViewIfNeeded()
        func minutes(_ value: Int) -> String { value == 0 ? "—" : String(localized: "\(value) min") }
        let texts = [
            statistics.words.formatted(), statistics.characters.formatted(),
            statistics.charactersExcludingSpaces.formatted(), statistics.paragraphs.formatted(),
            statistics.sentences.formatted(), statistics.lines.formatted(),
            minutes(statistics.readingMinutes), minutes(statistics.speakingMinutes),
        ]
        for (field, text) in zip(values, texts) { field.stringValue = text }
        (grid.cell(atColumnIndex: 0, rowIndex: 0).contentView as? NSTextField)?.stringValue = isSelection ? String(localized: "Selected words") : String(localized: "Words")
        if view.window?.firstResponder !== goalField.currentEditor() {
            goalField.stringValue = goal.map(String.init) ?? ""
        }
    }

    @objc private func goalChanged() {
        let value = goalField.integerValue
        onSetGoal?(value > 0 ? value : nil)
    }
}
