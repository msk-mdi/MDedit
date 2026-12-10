import Foundation

/// Snapshots of unsaved documents, written periodically so a crash or a forced
/// quit loses at most a few seconds of typing. A clean quit clears them.
///
/// Each snapshot is one JSON file named after the document's id, in
/// `~/Library/Application Support/MdEdit/Recovery`.
struct RecoveryStore {
    struct Snapshot: Codable, Equatable {
        var id: UUID
        /// The file the text belongs to, or nil for an untitled document.
        var url: URL?
        var text: String
        /// A digest of the file's text the edits were made to, so recovery
        /// can tell when the file changed since; nil in older snapshots.
        var base: String?
    }

    let directory: URL

    /// When to write snapshots: once typing pauses, and while it does not,
    /// still every so often. Waiting only for a pause wrote nothing for as
    /// long as someone kept typing, and a crash then lost all of it.
    struct Timing {
        /// How long typing must pause before a snapshot is written.
        var pause: TimeInterval = 2
        /// The longest a change goes without a snapshot, pause or not.
        var longest: TimeInterval = 10

        /// How long from now to write, given how long ago the oldest change
        /// not yet in a snapshot was made.
        func delay(sinceFirstChange elapsed: TimeInterval) -> TimeInterval {
            max(0, min(pause, longest - elapsed))
        }
    }

    static let standard = RecoveryStore(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MdEdit/Recovery", isDirectory: true)
    )

    private func file(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }

    /// Writes go one after another, off the main thread: each encodes and
    /// writes a whole document, every few seconds while someone types.
    /// Everything else waits for them, so a removal is never overtaken.
    private static let queue = DispatchQueue(label: "MdEdit.RecoveryStore", qos: .utility)

    func write(_ snapshot: Snapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file(for: snapshot.id), options: .atomic)
    }

    /// Writes a snapshot in the background, then says on the main thread
    /// how it went: nil, or why it could not be written. A failure dropped
    /// unseen (a full disk, a folder that cannot be written) left someone
    /// typing on with no copy to recover, and nothing to say so.
    func writeLater(_ snapshot: Snapshot, completion: (@MainActor @Sendable (Error?) -> Void)? = nil) {
        Self.queue.async {
            var failure: Error?
            do { try write(snapshot) } catch { failure = error }
            guard let completion else { return }
            DispatchQueue.main.async { [failure] in completion(failure) }
        }
    }

    /// A snapshot could not be written.
    struct WriteError: LocalizedError {
        var underlying: Error

        var errorDescription: String? {
            String(localized: "Unsaved changes can’t be backed up.")
        }

        var recoverySuggestion: String? {
            String(localized: "MdEdit couldn’t write its recovery copy: \(underlying.localizedDescription) Save your documents to keep your changes.")
        }
    }

    /// Removes a snapshot, after any write of it still queued: the queue is
    /// serial, so waiting here would only hold the main thread for that write.
    func remove(id: UUID) {
        Self.queue.async { try? FileManager.default.removeItem(at: file(for: id)) }
    }

    /// Every snapshot on disk; unreadable files are skipped.
    func snapshots() -> [Snapshot] {
        Self.queue.sync {}
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .sorted { modificationDate($0) < modificationDate($1) }
            .compactMap { try? JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: $0)) }
    }

    func removeAll() {
        Self.queue.sync { try? FileManager.default.removeItem(at: directory) }
    }

    private func modificationDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
}

/// The open windows and their tabs, restored at the next launch.
struct Session: Codable, Equatable {
    struct Tab: Codable, Equatable {
        var url: URL
        var selectedLocation: Int
        /// View modes; absent in sessions saved before they were remembered.
        var editorMode: EditorMode?
        var readLocked: Bool?
        /// Legacy field from sessions saved before the three-mode switcher.
        var sourceMode: Bool?
        var typewriterMode: Bool?
        var focusMode: Bool?

        init(
            url: URL,
            selectedLocation: Int,
            editorMode: EditorMode? = nil,
            readLocked: Bool? = nil,
            sourceMode: Bool? = nil,
            typewriterMode: Bool? = nil,
            focusMode: Bool? = nil
        ) {
            self.url = url
            self.selectedLocation = selectedLocation
            self.editorMode = editorMode
            self.readLocked = readLocked
            self.sourceMode = sourceMode
            self.typewriterMode = typewriterMode
            self.focusMode = focusMode
        }

        /// The view mode to restore, mapping legacy `sourceMode` tabs into Write mode.
        var resolvedEditorMode: EditorMode? {
            editorMode ?? sourceMode.map { $0 ? .write : .default }
        }
    }

    struct Window: Codable, Equatable {
        var tabs: [Tab]
        /// Index into `tabs`.
        var selectedIndex: Int
        /// The folder open in this window's sidebar.
        var workspace: URL?
        /// `NSWindow.frameDescriptor`, so windows come back where they were.
        var frame: String?

        init(tabs: [Tab], selectedIndex: Int, workspace: URL? = nil, frame: String? = nil) {
            self.tabs = tabs
            self.selectedIndex = selectedIndex
            self.workspace = workspace
            self.frame = frame
        }
    }

    var windows: [Window]

    init(windows: [Window]) {
        self.windows = windows
    }

    private enum CodingKeys: String, CodingKey {
        case windows
        // The single-window format written before there could be more than one.
        case tabs, selectedIndex
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let windows = try container.decodeIfPresent([Window].self, forKey: .windows) {
            self.windows = windows
        } else {
            windows = [Window(
                tabs: try container.decode([Tab].self, forKey: .tabs),
                selectedIndex: try container.decode(Int.self, forKey: .selectedIndex)
            )]
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(windows, forKey: .windows)
    }

    private static let key = "MdEditSession"

    static func load(from defaults: UserDefaults = .standard) -> Session? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
