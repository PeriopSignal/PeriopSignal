import Foundation

// Sign-in and sync (1.14): saved papers, read marks, starred tools and paper notes follow the reader between the app and the
// website. My Patient is never part of it. These are the rules; src/account.js has the same ones for the website, and both
// pass the cases in tools/account-sync-cases.json. AccountStore does the signing in and the requests.

/// reference.json "account". Without it there is no sign-in button and no request to anyone.
struct AccountConfig: Codable, Hashable {
    var apiKey: String
    var projectId: String
    var authDomain: String?
    /// Sign in with Apple is set up (docs/ACCOUNTS.md). Google is offered only beside it (App Review guideline 4.8).
    /// Called "apple" in 1.14.0, which is not signed for it and downloads this file too: "apple" must stay out of it.
    var appleSignIn: Bool?
    /// The iOS client ID of the same Google project.
    var googleClientID: String?

    var usable: Bool { !apiKey.isEmpty && !projectId.isEmpty && appleSignIn == true }
}

enum AccountSync {
    /// 1 or 0 for saved, read and starred; the text for a note.
    enum Value: Hashable {
        case flag(Int), text(String)
        var isSet: Bool {
            switch self {
            case .flag(let n): return n != 0
            case .text(let s): return !s.isEmpty
            }
        }
        var string: String {
            switch self {
            case .flag(let n): return String(n)
            case .text(let s): return s
            }
        }
    }
    struct Item: Hashable, Codable {
        var value: Value
        /// Milliseconds since 1970.
        var time: Int64
        init(_ value: Value, _ time: Int64) { self.value = value; self.time = time }
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            if let n = try? c.decode(Int.self) { value = .flag(n) } else { value = .text(try c.decode(String.self)) }
            time = Int64(try c.decode(Double.self))
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            switch value {
            case .flag(let n): try c.encode(n)
            case .text(let s): try c.encode(s)
            }
            try c.encode(time)
        }
    }
    /// "<kind>:<id>": s saved, r read, f starred tool, n paper note.
    typealias Items = [String: Item]
    typealias Here = [String: Value]

    static let keepRemoved: Int64 = 180 * 86_400_000
    static func none(_ key: String) -> Value { key.hasPrefix("n:") ? .text("") : .flag(0) }

    /// What changed here since the last sync gets the time `now`; what is gone is kept as removed.
    static func stamp(_ known: Items, _ here: Here, now: Int64) -> Items {
        var out = known
        for (k, v) in here where out[k]?.value != v { out[k] = Item(v, now) }
        for (k, i) in out where here[k] == nil && i.value.isSet { out[k] = Item(none(k), now) }
        return out
    }

    /// The later of the two for each item.
    static func merge(_ a: Items, _ b: Items, now: Int64) -> Items {
        let both = a.merging(b) { x, y in
            if x.time != y.time { return x.time > y.time ? x : y }
            return y.value.string.utf16.lexicographicallyPrecedes(x.value.string.utf16) ? x : y
        }
        return both.filter { $0.value.value.isSet || now - $0.value.time < keepRemoved }
    }

    /// The first sync of a device: nothing on either side is lost; two different notes on a paper are both kept.
    static func join(_ remote: Items, _ here: Here, now: Int64) -> Items {
        var out = remote
        for (k, v) in here {
            guard let r = out[k], r.value.isSet else { out[k] = Item(v, now); continue }
            if case .text(let there) = r.value, case .text(let mine) = v, !there.components(separatedBy: " · ").contains(mine) {
                out[k] = Item(.text(String((there + " · " + mine).prefix(280))), now)
            }
        }
        return out
    }

    /// What was changed here while a sync was under way, put on top of its result.
    static func during(_ items: Items, before: Here, after: Here, now: Int64) -> Items {
        items.merging(stamp(before.mapValues { Item($0, 0) }, after, now: now).filter { $0.value.time == now }) { $1 }
    }

    static func present(_ items: Items) -> Here { items.filter { $0.value.value.isSet }.mapValues(\.value) }

    /// Only well-formed items are taken from the server; one bad item does not lose the rest.
    static func clean(_ data: Data) -> Items {
        struct Any1: Decodable { var item: Item?; init(from d: Decoder) throws { item = try? Item(from: d) } }
        guard let raw = try? JSONDecoder().decode([String: Any1].self, from: data) else { return [:] }
        var out: Items = [:]
        for (k, a) in raw {
            guard let i = a.item, k.count > 2, k.count < 203, "srfn".contains(k.prefix(1)), k.dropFirst().hasPrefix(":") else { continue }
            switch i.value {
            case .text: if k.hasPrefix("n:") { out[k] = i }
            case .flag(let n): if !k.hasPrefix("n:"), n == 0 || n == 1 { out[k] = i }
            }
        }
        return out
    }
}
