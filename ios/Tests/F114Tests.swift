import XCTest
@testable import PeriopSignal

/// 1.14: emergency shortcuts, the buttons on a timer's notification, recently used tools, and quicker entry.
@MainActor
final class F114Tests: XCTestCase {

    // MARK: Emergency tools from outside the app

    func testEveryEmergencyToolOpensAToolOfTheEmergencyFolder() {
        for t in EmergencyTool.allCases {
            let route = RefRoute(key: t.routeKey)
            XCTAssertNotNil(route, t.rawValue)
            if let route { XCTAssertEqual(RefItem.folder(of: route), .emergency, t.rawValue) }
            XCTAssertEqual(HomeQuickAction.tool(HomeQuickAction.prefix + t.rawValue), t)
            XCTAssertEqual(t.url.host, "emergency")
        }
        XCTAssertNil(HomeQuickAction.tool("something.else"))
    }

    func testTheHomeScreenActionsAreTheFourTools() throws {
        let items = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UIApplicationShortcutItems") as? [[String: Any]])
        XCTAssertEqual(items.compactMap { ($0["UIApplicationShortcutItemType"] as? String).flatMap(HomeQuickAction.tool) }, EmergencyTool.allCases)
    }

    func testAWidgetLinkOpensTheToolOnTheReferenceTab() {
        let router = Router()
        router.open(.mh)
        XCTAssertEqual(router.selectedTab, .reference)
        XCTAssertEqual(router.pendingRefRoute?.key, "quickref:mhaus-mh")
    }

    func testAnEndedCodeStartsFreshAndARunningOneIsLeftAlone() {
        let s = AclsStore.shared
        let state = s.state, ended = s.ended
        defer { s.state = state; s.ended = ended }
        s.ended = ("10:00", "4:00"); s.state = nil
        s.startIfEnded()
        XCTAssertNotNil(s.state, "a new code's clock runs")
        XCTAssertNil(s.ended)
        s.state?.weight = 12
        s.startIfEnded()
        XCTAssertEqual(s.state?.weight, 12, "the running code is not started over")
    }

    // MARK: Timer buttons

    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private func data() throws -> CaseTimerData { try XCTUnwrap(CaseAntibiotics.current) }

    /// Cefazolin timed from t0, on an adult.
    private func antibioticCase(_ d: CaseTimerData) throws -> (PatientRecord, CaseReminder) {
        var r = PatientRecord()
        r.ageYears = 60
        r.fluids["ebl"] = 400
        r.timers.antibiotics = [AntibioticCourse(drug: "cefazolin", doses: [TimedEntry(time: t0, ebl: 0)], reminders: true)]
        let rem = try XCTUnwrap(CaseTimerEngine.reminders(r.timers, record: r, data: d).first { $0.kind == .antibiotic })
        return (r, rem)
    }

    func testGivenNowLogsOneDoseAndASecondTapLogsNone() throws {
        let d = try data()
        var (r, rem) = try antibioticCase(d)
        let due = try XCTUnwrap(rem.due)
        let q = CaseTimerRequest(caseID: UUID(), reminderID: rem.id, due: due, kind: .done, at: due.addingTimeInterval(60))
        XCTAssertEqual(CaseTimerActions.apply(q, to: &r, data: d), .applied)
        XCTAssertEqual(r.timers.antibiotics.first?.doses.count, 2)
        XCTAssertEqual(r.timers.antibiotics.first?.doses.last?.time, q.at, "the time of the tap")
        XCTAssertEqual(r.timers.antibiotics.first?.doses.last?.ebl, 400, "with the blood loss it was given at, as in the app")
        XCTAssertEqual(CaseTimerActions.apply(q, to: &r, data: d), .stale, "the same notification again")
        XCTAssertEqual(r.timers.antibiotics.first?.doses.count, 2)
    }

    func testRemindInTenMinutesMovesTheReminderAndLogsNothing() throws {
        let d = try data()
        var (r, rem) = try antibioticCase(d)
        let due = try XCTUnwrap(rem.due)
        let at = due.addingTimeInterval(120)
        XCTAssertEqual(CaseTimerActions.apply(CaseTimerRequest(caseID: UUID(), reminderID: rem.id, due: due, kind: .later(minutes: 10), at: at), to: &r, data: d), .applied)
        XCTAssertEqual(r.timers.antibiotics.first?.doses.count, 1)
        let moved = CaseTimerEngine.reminders(r.timers, record: r, data: d).first { $0.id == rem.id }?.due
        XCTAssertEqual(try XCTUnwrap(moved).timeIntervalSince(at), 600, accuracy: 1)
    }

    func testATypedValueIsReadOnlyWhenItIsOneNumber() {
        XCTAssertEqual(CaseTimerActions.number("480"), 480)
        XCTAssertEqual(CaseTimerActions.number(" 480 s "), 480)
        XCTAssertEqual(CaseTimerActions.number("142 mg/dL"), 142)
        for bad in ["", "abc", "480 520", "-480", "48000", "4 80"] { XCTAssertNil(CaseTimerActions.number(bad), bad) }
    }

    func testANotificationSaysWhichCaseAndReminderAndNothingAboutThePatient() throws {
        let id = UUID()
        let info = CaseTimerNotifier.userInfo(caseID: id, reminderID: "abx.cefazolin", due: t0)
        XCTAssertEqual(Set(info.keys), ["tab", "timerCase", "timerID", "timerDue"])
        let asked = CaseTimerNotifier.request(action: "ps.timer.action.given", text: nil, info: info, now: t0)
        XCTAssertEqual(asked?.request, CaseTimerRequest(caseID: id, reminderID: "abx.cefazolin", due: t0, kind: .done, at: t0))
        XCTAssertNil(CaseTimerNotifier.request(action: "com.apple.UNNotificationDefaultActionIdentifier", text: nil, info: info), "a tap on the notification itself opens the app")
        let typo = CaseTimerNotifier.request(action: "ps.timer.action.value", text: "four", info: info)
        XCTAssertNotNil(typo?.problem, "said, not dropped")
        XCTAssertNil(typo?.request)
    }

    // MARK: Recently used

    func testRecentToolsAreNewestFirstWithoutEmergencyFoldersOrStars() throws {
        let suite = "f114.recents"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let s = RecentTools(defaults: defaults)
        for key in ["infusions", "abg", "acls", "infusions"] { if let r = RefRoute(key: key) { s.opened(r) } }
        s.opened(.folder(.medications))
        XCTAssertEqual(s.keys.first, "infusions")
        XCTAssertFalse(s.keys.contains("acls"))
        XCTAssertEqual(Set(s.keys).count, s.keys.count)
        XCTAssertFalse(s.items(starred: ["infusions"]).contains { $0.route.key == "infusions" })
        XCTAssertEqual(RecentTools(defaults: defaults).keys, s.keys, "kept")
        XCTAssertEqual(RefHomeSection.order(hasFavorites: true, hasRecents: true), [.emergency, .recents, .favorites, .folders])
    }

    // MARK: Quicker entry

    func testTubeChipsChangeOnlyTheirPart() {
        XCTAssertEqual(TubeEntry.setting(size: "7.5", in: ""), "7.5 ETT")
        XCTAssertEqual(TubeEntry.setting(depth: "22", in: "7.5 ETT"), "7.5 ETT (22 cm)")
        XCTAssertEqual(TubeEntry.setting(size: "8.0", in: "7.5 cuffed ETT (22 cm)"), "8.0 cuffed ETT (22 cm)")
        XCTAssertEqual(TubeEntry.setting(depth: "24", in: "8 ETT, 23 cm at the lip"), "8 ETT, 24 cm at the lip")
        XCTAssertEqual(TubeEntry.setting(size: "7.0", in: "(21 cm)"), "7.0 ETT (21 cm)")
        XCTAssertEqual(TubeEntry.size("8.0 cuffed ETT (23 cm)"), "8.0")
        XCTAssertEqual(TubeEntry.depth("8.0 ETT at 23"), "23")
        XCTAssertTrue(TubeEntry.isDoubleLumen("37 Fr L DLT"))
        XCTAssertFalse(TubeEntry.isDoubleLumen("7.5 ETT"))
    }

    func testEventTimeIsAddedOnce() {
        let now = Date()
        let t = PatientSummary.time(now)
        XCTAssertEqual(EventEntry.stamped("", now: now), t + " ")
        XCTAssertEqual(EventEntry.stamped(t + " ", now: now), t + " ")
        XCTAssertEqual(EventEntry.stamped("Hypotension", now: now), "Hypotension; " + t + " ")
    }

    func testOutputAddsToTheTotal() {
        XCTAssertEqual(BloodProducts.adding(250, to: nil), 250)
        XCTAssertEqual(BloodProducts.adding(50, to: 300), 350)
        XCTAssertEqual(BloodProducts.adding(250, to: BloodProducts.fluidLimit), BloodProducts.fluidLimit)
    }

    private func labs(_ line: String, tab: QuickAddTab) -> [String: Double] {
        var r = PatientRecord()
        PatientNote.apply(QuickAdd.read(line, record: r, tab: tab).findings.map(\.change), to: &r)
        return tab == .intraop ? (r.intraopLabs.last?.values ?? [:]) : r.labs
    }

    func testLabNamesTypedInSmallLettersAreRead() {
        let v = labs("k 4.1 na 138 cl 104", tab: .preop)
        XCTAssertEqual(v["k"], 4.1); XCTAssertEqual(v["na"], 138); XCTAssertEqual(v["cl"], 104)
        XCTAssertEqual(labs("act 480", tab: .intraop)["act"], 480)
    }

    func testSmallLettersThatAreNotALabStayUnread() {
        for line in ["k 10", "vitamin k 2.5 mg", "allergies na", "to be 5"] {
            let v = labs(line, tab: .preop)
            XCTAssertNil(v["k"], line); XCTAssertNil(v["na"], line); XCTAssertNil(v["be"], line)
        }
    }

    func testAGaugeASideAndAVeinIsAnIV() {
        XCTAssertNotNil(PatientNote.deviceCue.first("18g L AC"))
        XCTAssertNotNil(PatientNote.deviceCue.first("L hand 20g"))
        XCTAssertNil(PatientNote.deviceCue.first("20g R wrist"), "could be an arterial line")
        XCTAssertNil(PatientNote.deviceCue.first("18g"), "a gauge alone is not a line")
    }
}
