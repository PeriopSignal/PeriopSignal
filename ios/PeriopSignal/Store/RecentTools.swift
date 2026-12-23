import Foundation
import Observation

/// The Reference tools opened last, newest first, on this device only (1.14).
@MainActor
@Observable
final class RecentTools {
    static let kept = 8
    static let shown = 4
    private static let key = "ps.recentTools"

    private(set) var keys: [String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        keys = defaults.stringArray(forKey: Self.key) ?? []
        #if DEBUG
        // CI screenshots: -ps.recents.debug "infusions,abg" for this launch only.
        let seed = LaunchSeed.string("ps.recents.debug")
        if !seed.isEmpty { keys = seed.split(separator: ",").map(String.init) }
        #endif
    }

    /// A folder is not a tool, and the Emergency tools have the first row already.
    func opened(_ route: RefRoute) {
        guard let item = RefItem.item(for: route), RefItem.folder(of: item.route) != .emergency else { return }
        let k = item.route.key
        guard keys.first != k else { return }
        keys = Array(([k] + keys.filter { $0 != k }).prefix(Self.kept))
        defaults.set(keys, forKey: Self.key)
    }

    func items(starred: [String]) -> [RefItem] {
        Array(keys.filter { !starred.contains($0) }.compactMap { RefItem.item(forKey: $0) }.prefix(Self.shown))
    }
}
