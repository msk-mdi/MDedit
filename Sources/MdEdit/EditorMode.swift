import Foundation

/// How the editor renders markdown.
enum EditorMode: String, CaseIterable, Codable, Hashable {
    /// Live preview: rendered markdown with raw syntax revealed on the active line.
    case `default`
    /// Unrendered markdown in the body font: headings and inline styles stay,
    /// every marker is visible, and images, tables and math stay as source.
    case write
    /// Full rendered markdown everywhere, never revealing syntax on the active line.
    case read

    /// Cycles Default → Write → Read → Default.
    var next: Self {
        switch self {
        case .default: .write
        case .write: .read
        case .read: .default
        }
    }

    var title: String {
        switch self {
        case .default: String(localized: "Default")
        case .write: String(localized: "Write")
        case .read: String(localized: "Read")
        }
    }

    var menuTag: Int {
        switch self {
        case .default: 1
        case .write: 2
        case .read: 3
        }
    }

    init?(menuTag: Int) {
        switch menuTag {
        case 1: self = .default
        case 2: self = .write
        case 3: self = .read
        default: return nil
        }
    }
}
