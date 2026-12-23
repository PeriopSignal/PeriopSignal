import Foundation
import Observation

/// A count of the cases done (1.14): the operation, the month and what was done, never who. Off until the reader turns it
/// on; written when a case is ended; in a protected file on this phone, out of iCloud and backups.
struct CaseLogEntry: Codable, Hashable, Identifiable {
    var id = UUID()
    /// "2026-12": no day, so an entry cannot be matched to a date of service.
    var month: String
    /// The operation from the app's own list ("CABG x3"); "Other" for a typed one, whose words could name someone.
    var type: String
    var cardiac = false
    var tee = false
    var blocks = 0
    var neuraxial = false
    var arterial = false
    var central = false
    var pac = false

    static func month(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// nil: nothing was planned or done, so there is no case to count.
    init?(_ r: PatientRecord, now: Date) {
        let planned = r.plannedItems
        guard !planned.isEmpty else { return nil }
        let known = r.recognizedProcedures
        month = Self.month(now)
        type = known.first?.name ?? "Other"
        cardiac = known.contains(where: \.cardiac)
        let kinds = r.devices.map(\.kind)
        func has(_ k: DeviceKind) -> Bool { kinds.contains(k) }
        // Only what was done here: a line there on arrival is not this case's.
        func placed(_ k: DeviceKind) -> Bool { r.devices.contains { $0.kind == k && $0.placedIntraop } }
        tee = has(.teeProbe) || !r.intraopEcho.isEmpty || !r.intraopEchoPost.isEmpty || !r.echo.trimmingCharacters(in: .whitespaces).isEmpty
        let spinal = placed(.epidural) || placed(.spinal)
        neuraxial = spinal || r.regional.contains { Self.isNeuraxial($0.technique) }
        blocks = max(r.devices.filter { ($0.kind == .block || $0.kind == .perineuralCatheter) && $0.placedIntraop }.count,
                     r.regional.filter { !$0.technique.isEmpty && !Self.isNeuraxial($0.technique) }.count)
        arterial = placed(.arterial); central = placed(.cvc) || placed(.pac); pac = placed(.pac)
    }

    private static func isNeuraxial(_ t: String) -> Bool {
        t.range(of: #"spinal|epidural|\bcse\b|caudal"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

@MainActor
@Observable
final class CaseLog {
    private(set) var entries: [CaseLogEntry] = []
    var enabled: Bool { didSet { defaults.set(enabled, forKey: "ps.caseLog.on") } }
    private let url: URL?
    private let defaults: UserDefaults

    init(url: URL?, defaults: UserDefaults = .standard) {
        self.url = url
        self.defaults = defaults
        enabled = defaults.bool(forKey: "ps.caseLog.on")
        if let url, let d = try? Data(contentsOf: url) { entries = (try? JSONDecoder().decode([CaseLogEntry].self, from: d)) ?? [] }
    }

    func add(_ r: PatientRecord, now: Date) {
        guard enabled, let e = CaseLogEntry(r, now: now) else { return }
        reloadIfEmpty()
        entries.append(e)
        save()
    }

    func remove(_ id: UUID) { entries.removeAll { $0.id == id }; save() }
    func removeAll() { entries = []; save() }

    /// The file cannot be read while the phone is locked: an app started then must not write over it.
    private func reloadIfEmpty() {
        guard entries.isEmpty, let url, let d = try? Data(contentsOf: url) else { return }
        entries = (try? JSONDecoder().decode([CaseLogEntry].self, from: d)) ?? []
    }

    private func save() {
        guard var url, let d = try? JSONEncoder().encode(entries) else { return }
        try? d.write(to: url, options: [.atomic, .completeFileProtection])
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? url.setResourceValues(v)
    }

    struct Count: Hashable { var name: String; var n: Int }
    static func byType(_ list: [CaseLogEntry]) -> [Count] {
        Dictionary(grouping: list, by: \.type).map { Count(name: $0.key, n: $0.value.count) }
            .sorted { ($1.n, $0.name) < ($0.n, $1.name) }
    }

    static func csv(_ list: [CaseLogEntry]) -> String {
        func yes(_ b: Bool) -> String { b ? "1" : "0" }
        return (["month,operation,cardiac,tee,blocks,neuraxial,arterial_line,central_line,pa_catheter"] + list.map { e in
            [e.month, "\"" + e.type.replacingOccurrences(of: "\"", with: "'") + "\"", yes(e.cardiac), yes(e.tee), String(e.blocks), yes(e.neuraxial),
             yes(e.arterial), yes(e.central), yes(e.pac)].joined(separator: ",")
        }).joined(separator: "\n")
    }
}
