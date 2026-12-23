import Foundation
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Turns the case timers of every open case into local notifications (they fire with the app closed and show on the lock
/// screen) and one Live Activity counting down to the next. A notification carries the reminder and the room or case
/// number ("OR 12 · Cefazolin redose due"), never a patient detail. Called whenever the case book changes; it does
/// nothing when the timers' content is a draft in a release build, or in a screenshot run.
@MainActor
final class CaseTimerNotifier {
    static let shared = CaseTimerNotifier()
    static let prefix = "ps.timer."

    /// The app's stores, for the buttons on a notification (set at launch, before anything is on screen).
    weak var store: PatientStore?
    weak var refs: ReferenceStore?

    private var signature = ""
    private var asked = false

    /// The first time a timer starts: ask for notifications if the reader hasn't been asked yet.
    func requestPermissionIfNeeded() {
        guard !asked, PatientTips.launch == .normal else { return }
        asked = true
        Task {
            let c = UNUserNotificationCenter.current()
            if await c.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await c.requestAuthorization(options: [.alert, .sound, .badge])
            }
        }
    }

    private var scheduling: Task<Void, Never>?

    func sync(book: PatientCaseBook, data: CaseTimerData?, now: Date = Date()) {
        // No data yet (it is still loading at launch): the reminders already set stand until it is there.
        guard PatientTips.launch == .normal, let data else { return }
        var items: [CaseTimerItem] = []
        // Most edits are made with no timer running in any case, and then there is nothing to work out.
        if DraftGate.shows("caseTimers"), book.cases.contains(where: { !$0.record.timers.isEmpty }) {
            items = CaseTimerSchedule.items(book.cases.map { (id: $0.id, label: $0.label, record: $0.record) }, data: data)
        }
        let sig = items.map { "\($0.id)|\($0.reminder.title)|\($0.reminder.due?.timeIntervalSince1970 ?? 0)" }.joined(separator: ";")
        guard sig != signature else { return }
        signature = sig
        let timed = items.filter { $0.reminder.due != nil }
        // One at a time, the newest last: two at once could each put back a reminder the other had just removed.
        let previous = scheduling
        previous?.cancel()
        scheduling = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await schedule(timed, now: now)
        }
        updateActivity(timed)
    }

    private func schedule(_ items: [CaseTimerItem], now: Date) async {
        let c = UNUserNotificationCenter.current()
        let old = await c.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
        c.removePendingNotificationRequests(withIdentifiers: old)
        for item in items {
            if Task.isCancelled { return }   // a newer list replaces this one
            guard let due = item.reminder.due, due.timeIntervalSince(now) > 5 else { continue }
            let content = UNMutableNotificationContent()
            content.title = item.caseLabel + " · " + item.reminder.title + " due"
            content.body = item.reminder.detail
            content.sound = .default
            content.threadIdentifier = "ps.timers"
            content.categoryIdentifier = CaseTimerActions.Category(item.reminder.kind).rawValue
            content.userInfo = Self.userInfo(caseID: item.caseID, reminderID: item.reminder.id, due: due)
            // Time Sensitive (breaking through Focus) needs that capability on the App ID; until it is added, .active.
            content.interruptionLevel = .active
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: due.timeIntervalSince(now), repeats: false)
            try? await c.add(UNNotificationRequest(identifier: Self.prefix + item.id, content: content, trigger: trigger))
        }
    }

    private func updateActivity(_ items: [CaseTimerItem]) {
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let running = Activity<CaseTimerActivityAttributes>.activities
        guard let next = items.first, let due = next.reminder.due else {
            Task { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let state = CaseTimerActivityAttributes.ContentState(title: next.reminder.title, caseLabel: next.caseLabel, due: due,
                                                             more: max(0, items.count - 1))
        let content = ActivityContent(state: state, staleDate: nil)
        if let a = running.first {
            Task { await a.update(content) }
        } else {
            _ = try? Activity.request(attributes: CaseTimerActivityAttributes(), content: content)
        }
        #endif
    }
}

// MARK: - The buttons on a notification (1.14)

extension CaseTimerNotifier {
    private static let given = "ps.timer.action.given", sent = "ps.timer.action.sent"
    private static let value = "ps.timer.action.value", later = "ps.timer.action.later"
    private static let queueKey = "ps.timer.queue"

    static func userInfo(caseID: UUID, reminderID: String, due: Date) -> [String: Any] {
        ["tab": "patient", "timerCase": caseID.uuidString, "timerID": reminderID, "timerDue": due.timeIntervalSinceReferenceDate]
    }

    /// At launch: which buttons each kind of reminder has. Logging asks for the phone to be unlocked (the cases cannot be read
    /// before, and a pocket cannot log a dose); being reminded again does not.
    static func registerButtons() {
        let unlock: UNNotificationActionOptions = [.authenticationRequired]
        let later = UNNotificationAction(identifier: Self.later, title: "Remind in 10 min", options: [])
        let given = UNNotificationAction(identifier: Self.given, title: "Given now", options: unlock)
        let sent = UNNotificationAction(identifier: Self.sent, title: "Sent now", options: unlock)
        let act = UNTextInputNotificationAction(identifier: Self.value, title: "Log ACT", options: unlock,
                                                textInputButtonTitle: "Log", textInputPlaceholder: "Seconds")
        let glucose = UNTextInputNotificationAction(identifier: Self.value, title: "Log glucose", options: unlock,
                                                    textInputButtonTitle: "Log", textInputPlaceholder: "mg/dL")
        func category(_ c: CaseTimerActions.Category, _ first: UNNotificationAction) -> UNNotificationCategory {
            UNNotificationCategory(identifier: c.rawValue, actions: [first, later], intentIdentifiers: [])
        }
        UNUserNotificationCenter.current().setNotificationCategories([
            category(.given, given), category(.sent, sent), category(.act, act), category(.glucose, glucose),
        ])
    }

    /// A tap on a timer's notification: what it asks for. nil: not one of these buttons (the notification itself was tapped).
    static func request(action: String, text: String?, info: [AnyHashable: Any], now: Date = Date()) -> (request: CaseTimerRequest?, problem: String?)? {
        guard let c = (info["timerCase"] as? String).flatMap(UUID.init(uuidString:)), let id = info["timerID"] as? String,
              let due = info["timerDue"] as? Double else { return nil }
        let kind: CaseTimerRequest.Kind
        switch action {
        case Self.given, Self.sent: kind = .done
        case Self.later: kind = .later(minutes: CaseTimerActions.laterMinutes)
        case Self.value:
            guard let v = CaseTimerActions.number(text ?? "") else { return (nil, "“\(text ?? "")” is not a number.") }
            kind = .value(v)
        default: return nil
        }
        return (CaseTimerRequest(caseID: c, reminderID: id, due: Date(timeIntervalSinceReferenceDate: due), kind: kind, at: now), nil)
    }

    /// Carries a button out. The app may have been started in the background for it, with nothing on screen.
    func perform(_ q: CaseTimerRequest, title: String) async {
        guard let store, let data = refs?.caseTimers ?? CaseAntibiotics.current else { return }
        switch store.apply(q, data: data) {
        case .applied?:
            store.flush()
            sync(book: store.book, data: data)
            await scheduling?.value
        case .stale?:
            break
        case .refused(let why)?:
            await tell("Not logged. " + why, title: title)
        case nil:
            // The phone is locked, so the cases cannot be read: kept, with the time of the tap, until the app opens.
            queue(q)
            if case .later(let minutes) = q.kind { await remindAgain(q, title: title, minutes: minutes) }
            else { await tell("Not logged yet. Open Periop Signal to finish.", title: title) }
        }
    }

    /// Buttons tapped while the cases could not be read (call once they can be).
    func performQueued() {
        guard let raw = UserDefaults.standard.data(forKey: Self.queueKey), let store, store.loaded,
              let data = refs?.caseTimers ?? CaseAntibiotics.current else { return }
        UserDefaults.standard.removeObject(forKey: Self.queueKey)
        for q in (try? JSONDecoder().decode([CaseTimerRequest].self, from: raw)) ?? [] { _ = store.apply(q, data: data) }
    }

    private func queue(_ q: CaseTimerRequest) {
        let old = UserDefaults.standard.data(forKey: Self.queueKey).flatMap { try? JSONDecoder().decode([CaseTimerRequest].self, from: $0) } ?? []
        // A second tap on the same reminder replaces the first.
        let list = old.filter { $0.caseID != q.caseID || $0.reminderID != q.reminderID } + [q]
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: Self.queueKey)
    }

    private func remindAgain(_ q: CaseTimerRequest, title: String, minutes: Double) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.sound = .default
        content.threadIdentifier = "ps.timers"
        content.userInfo = Self.userInfo(caseID: q.caseID, reminderID: q.reminderID, due: q.due)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: minutes * 60, repeats: false)
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: Self.prefix + q.caseID.uuidString + "." + q.reminderID, content: content, trigger: trigger))
    }

    /// A dose the reader believes is logged must be: when it is not, it says so at once.
    func tell(_ text: String, title: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        content.sound = .default
        content.threadIdentifier = "ps.timers"
        content.userInfo = ["tab": "patient"]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "ps.timernote", content: content, trigger: nil))
    }
}
