import Foundation

// The buttons on a case timer's notification (1.14): log what was due, or be reminded again, without opening the app.
// The rules are Case Timers' own (CaseTimers.markDone, logACT, snooze): "Given now" is the same as "Given" in the running
// list, with no dose worked out or written by the notification. Everything here is pure; CaseTimerNotifier does the rest.

/// What a button asked for, on which reminder of which case, and when it was tapped. No patient detail.
struct CaseTimerRequest: Codable, Equatable {
    enum Kind: Codable, Equatable {
        /// The redose was given, the lab was sent.
        case done
        /// An ACT (s) or a glucose (mg/dL), typed on the notification.
        case value(Double)
        case later(minutes: Double)
    }

    var caseID: UUID
    /// CaseReminder.id
    var reminderID: String
    /// The due time the notification was for: a reminder that has moved since (logged in the app already) is left alone.
    var due: Date
    var kind: Kind
    var at: Date
}

enum CaseTimerActions {
    enum Outcome: Equatable {
        case applied
        /// Logged or stopped since, or the case has ended: nothing to do.
        case stale
        /// The value typed is not one the app would log.
        case refused(String)
    }

    /// The category (its set of buttons) a reminder's notification carries.
    enum Category: String, CaseIterable {
        case given = "ps.timer.given", sent = "ps.timer.sent", act = "ps.timer.act", glucose = "ps.timer.glucose"

        init(_ kind: CaseReminder.Kind) {
            switch kind {
            case .antibiotic, .longCase, .bloodLoss: self = .given
            case .abg, .lab: self = .sent
            case .act, .protamineACT: self = .act
            case .glucose: self = .glucose
            }
        }
    }

    static let laterMinutes = 10.0

    /// Applies a request to a case's record.
    static func apply(_ q: CaseTimerRequest, to r: inout PatientRecord, data d: CaseTimerData) -> Outcome {
        guard let rem = CaseTimerEngine.reminders(r.timers, record: r, data: d).first(where: { $0.id == q.reminderID }),
              let due = rem.due, abs(due.timeIntervalSince(q.due)) < 1 else { return .stale }
        switch q.kind {
        case .later(let minutes):
            // From the tap, also when it was tapped a little before the app could write it.
            r.timers.snooze(rem, minutes: minutes, now: max(q.at, due))
            return .applied
        case .done:
            return r.timers.markDone(rem, now: q.at, ebl: r.fluids["ebl"]) ? .applied : .refused("This one needs a value.")
        case .value(let v):
            switch rem.kind {
            case .act, .protamineACT:
                guard r.timers.heparin != nil else { return .stale }
                if let stop = CaseTimerEngine.actIssues(seconds: v).first(where: { $0.level >= .confirm }) { return .refused(stop.text) }
                r.timers.heparin?.logACT(seconds: v, at: q.at, kind: .act)
                r.timers.snoozes[rem.id] = nil
                return .applied
            case .glucose:
                guard r.timers.checks["glucose"] != nil else { return .stale }
                guard v > 0 else { return .refused("A glucose is entered in mg/dL.") }
                r.timers.checks["glucose"]?.done.append(TimedEntry(time: q.at, value: v))
                r.timers.snoozes[rem.id] = nil
                return .applied
            default:
                return .refused("This one takes no value.")
            }
        }
    }

    /// "480", "480 s", "480 sec": one number and at most its unit; anything else is not guessed at.
    static func number(_ typed: String) -> Double? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let m = t.wholeMatch(of: #/(\d{1,4})(?:[.,](\d))?\s*(?:s|sec|seconds|mg/dl)?\.?/#) else { return nil }
        return Double(String(m.1) + "." + (m.2.map(String.init) ?? "0"))
    }
}
