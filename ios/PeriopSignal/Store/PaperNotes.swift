import Foundation
import Observation

/// One private line per paper (1.14), by post id. Mirrored to the reader's own iCloud like the saved posts.
@MainActor
@Observable
final class PaperNotes {
    static let limit = 280
    private(set) var notes: [String: String] = [:]
    private let key = "ps.paperNotes"
    private let kv = NSUbiquitousKeyValueStore.default
    private let defaults: UserDefaults
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let local = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        let cloud = kv.dictionary(forKey: key) as? [String: String] ?? [:]
        // A note written on this phone while iCloud was away is kept.
        notes = cloud.merging(local) { _, here in here }
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kv, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.adoptCloud() }
        }
    }

    subscript(id: String) -> String { notes[id] ?? "" }

    func set(_ text: String, for id: String) {
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.limit))
        guard t != self[id] else { return }
        notes[id] = t.isEmpty ? nil : t
        persist()
    }

    /// The list as another of the reader's devices has it (AccountStore).
    func replace(_ new: [String: String]) { if new != notes { notes = new; persist() } }

    private func persist() {
        defaults.set(notes, forKey: key)
        kv.set(notes, forKey: key)
        kv.synchronize()
    }

    /// The posts whose note holds `q` (lowercase).
    func ids(matching q: String) -> Set<String> { Set(notes.filter { $0.value.lowercased().contains(q) }.keys) }

    private func adoptCloud() {
        guard let cloud = kv.dictionary(forKey: key) as? [String: String] else { return }
        notes = cloud
        defaults.set(cloud, forKey: key)
    }
}
