import Foundation

// Case starters (1.14): one tap for a usual operation. A starter adds the operation (which fills the planned anesthetic and
// the risk inputs, as choosing it does) and what the heparin is for. Its timers start with a second tap, in the room, so a
// case set up the evening before does not send a reminder in the night. No drug, dose or line is written.
// The list is in reference.json ("caseStarters"), approved 2026-12-23; without "reviewed" the released app hides it.

struct CaseStarterData: Codable, Hashable {
    struct Check: Codable, Hashable { var id: String; var minutes: Double }
    struct Starter: Codable, Hashable, Identifiable {
        var id: String
        var name: String
        /// ProcedureCatalog id.
        var procedure: String
        /// CaseTimerData.heparinPurposes id; nil: none.
        var heparin: String?
        var checks: [Check]
    }
    var reviewed: String?
    var starters: [Starter]
}

enum CaseStarters {
    static func apply(_ s: CaseStarterData.Starter, to r: inout PatientRecord, timers d: CaseTimerData?) {
        guard let p = ProcedureCatalog.byID(s.procedure) else { return }
        r.setProcedures([PlannedProcedure(p)])
        if r.timers.heparin == nil, let h = s.heparin, let purpose = d?.heparinPurposes.first(where: { $0.id == h }) {
            r.timers.heparin = HeparinCourse(purpose: h, goal: CaseTimerEngine.presetGoal(purpose), actEvery: purpose.actEvery.first ?? 30)
        }
    }

    /// The starter whose operation this case has, however it was entered.
    static func starter(for r: PatientRecord, in d: CaseStarterData?) -> CaseStarterData.Starter? {
        let ids = Set(r.recognizedProcedures.map(\.id))
        return d?.starters.first { ids.contains($0.procedure) }
    }

    /// Its checks that are not running yet.
    static func waiting(_ s: CaseStarterData.Starter, _ r: PatientRecord, timers d: CaseTimerData?) -> [(def: LabCheckDef, minutes: Double)] {
        s.checks.compactMap { c in
            guard r.timers.checks[c.id] == nil, let def = d?.checks.first(where: { $0.id == c.id }) else { return nil }
            return (def, c.minutes)
        }
    }

    static func startChecks(_ s: CaseStarterData.Starter, in r: inout PatientRecord, timers d: CaseTimerData?, now: Date) {
        for w in waiting(s, r, timers: d) { r.timers.checks[w.def.id] = LabCheckCourse(every: w.minutes, started: now) }
    }
}
