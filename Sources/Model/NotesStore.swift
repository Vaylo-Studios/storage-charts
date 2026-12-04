import Foundation

/// Notes the user pins to files and folders, keyed by path and saved to
/// ~/Library/Application Support/Storage Charts/notes.json.
@MainActor
final class NotesStore: ObservableObject {
    struct Note: Codable {
        var text: String
        var updated: Date
    }

    @Published private(set) var notes: [String: Note] = [:]
    private let file: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Storage Charts", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        file = base.appendingPathComponent("notes.json")
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder().decode([String: Note].self, from: data) {
            notes = decoded
        }
    }

    func text(for path: String) -> String? { notes[path]?.text }

    func set(_ text: String, for path: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            notes.removeValue(forKey: path)
        } else {
            notes[path] = Note(text: trimmed, updated: Date())
        }
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(notes) {
            try? data.write(to: file, options: .atomic)
        }
    }
}
