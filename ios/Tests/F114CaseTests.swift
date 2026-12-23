import XCTest
@testable import PeriopSignal

/// 1.14: papers for the case, paper notes, report a problem, case starters and the case log.
@MainActor
final class F114CaseTests: XCTestCase {
    func testASourceLabelIsNotCutInsideABracket() {
        XCTAssertEqual(CaseTimerEngine.shortLabel("JTS Damage Control Resuscitation CPG (2019, calcium update 2023)"), "JTS Damage Control Resuscitation CPG")
        XCTAssertEqual(CaseTimerEngine.shortLabel("Kcentra (4F-PCC), FDA label"), "Kcentra (4F-PCC)")
        XCTAssertEqual(CaseTimerEngine.shortLabel("Bratzler 2013, ASHP"), "Bratzler 2013")
    }

    private func post(_ id: String, _ headline: String, topics: [String] = ["cardiac"], impact: Int = 2, date: String = "2026-10-01") throws -> Post {
        let j: [String: Any] = ["id": id, "date": date, "journal": "J", "jshort": "J", "kind": "RCT", "topics": topics, "headline": headline,
                                "summary": "S", "takeHome": ["T"], "deepDive": "D", "url": "https://example.org/" + id, "impact": impact]
        return try JSONDecoder().decode(Post.self, from: JSONSerialization.data(withJSONObject: j))
    }
    private func record(_ ids: String..., age: Double? = 60) throws -> PatientRecord {
        var r = PatientRecord()
        r.ageYears = age
        r.setProcedures(try ids.map { PlannedProcedure(try XCTUnwrap(ProcedureCatalog.byID($0), $0)) })
        return r
    }
    private func bundle() throws -> ReferenceBundle {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reference", withExtension: "json"))
        return try JSONDecoder().decode(ReferenceBundle.self, from: Data(contentsOf: url))
    }

    // MARK: Papers for this case

    func testPapersNameTheOperation() throws {
        let posts = [try post("a", "Albumin priming in CABG"), try post("b", "LVAD anticoagulation without aspirin"),
                     try post("c", "Dexmedetomidine after cardiac surgery"), try post("d", "Tranexamic acid in hip fracture", topics: ["regional"])]
        XCTAssertEqual(CasePapers.matches(try record("cabg"), posts: posts).map(\.post.id), ["a", "c"], "the operation first, then cardiac surgery")
        XCTAssertEqual(CasePapers.matches(try record("lvad"), posts: posts).first?.post.id, "b")
        XCTAssertTrue(CasePapers.matches(PatientRecord(), posts: posts).isEmpty)
        XCTAssertTrue(CasePapers.matches(try record("tonsillectomy", age: 30), posts: posts).isEmpty, "none fits: nothing shown")
    }

    func testAPaperOnChildrenIsNotForAnAdult() throws {
        let posts = [try post("kid", "Albumin in pediatric CABG", topics: ["pedsCardiac"])]
        XCTAssertTrue(CasePapers.matches(try record("cabg"), posts: posts).isEmpty)
    }

    func testNoncardiacSurgeryIsNotCardiacSurgery() throws {
        XCTAssertTrue(CasePapers.matches(try record("cabg"), posts: [try post("n", "Troponin after noncardiac surgery")]).isEmpty)
    }

    func testAtMostThreePapers() throws {
        let posts = try (0..<6).map { try post("p\($0)", "CABG trial \($0)", impact: $0 == 4 ? 3 : 1) }
        let m = CasePapers.matches(try record("cabg"), posts: posts)
        XCTAssertEqual(m.count, 3)
        XCTAssertEqual(m.first?.post.id, "p4", "a landmark paper first")
    }

    // MARK: Notes and reports

    func testANoteIsKeptAndAnEmptyOneRemoved() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "F114CaseTests"))
        d.removePersistentDomain(forName: "F114CaseTests")
        let n = PaperNotes(defaults: d)
        n.set("  Ask the perfusionist  ", for: "a")
        XCTAssertEqual(n["a"], "Ask the perfusionist")
        XCTAssertTrue(n.ids(matching: "perfusion").contains("a"))
        n.set(" ", for: "a")
        XCTAssertNil(n.notes["a"])
    }

    func testReportNamesTheItemAndNeedsAnAddress() throws {
        XCTAssertNil(ReportProblem.url("ACLS", id: "acls", to: nil))
        XCTAssertNil(ReportProblem.url("ACLS", id: "acls", to: ""))
        let u = try XCTUnwrap(ReportProblem.url("Dose A + B", id: "ref:x", to: "reports@example.org"))
        XCTAssertEqual(u.scheme, "mailto")
        XCTAssertTrue(u.absoluteString.contains("%2B"))
        XCTAssertTrue(u.absoluteString.contains("ref:x"))
    }

    // MARK: Case starters

    func testEveryStarterIsWholeAndMatchesTheApprovedList() throws {
        let b = try bundle()
        let d = try XCTUnwrap(b.caseStarters), t = try XCTUnwrap(b.caseTimers)
        // The list as approved on 2026-12-23. A change to it needs a new approval, and a new date.
        XCTAssertEqual(d.reviewed, "2026-12-23")
        XCTAssertEqual(d.starters.map { s in
            s.name + "|" + (s.heparin ?? "") + "|" + s.checks.map { $0.id + " " + NumText.short($0.minutes) }.joined(separator: ", ")
        }, [
            "CABG on pump|bypass|abg 30, glucose 30",
            "Off-pump CABG|offpump|abg 60, glucose 60",
            "AVR|bypass|abg 30, glucose 30",
            "MVR|bypass|abg 30, glucose 30",
            "LVAD|bypass|abg 30, glucose 30",
            "Heart transplant|bypass|abg 30, glucose 30",
            "TAVR|tavr|",
            "Lung transplant||abg 60, glucose 60",
            "Liver transplant||abg 60, glucose 60, coag 60",
            "Open AAA|vascular|abg 60",
            "Carotid|vascular|",
            "VATS lobectomy||",
            "Cesarean||",
        ])
        DraftGate.update(from: b)
        XCTAssertFalse(DraftGate.isDraft("caseStarters"), "shown in the released app")
        for s in d.starters {
            var r = PatientRecord()
            CaseStarters.apply(s, to: &r, timers: t)
            XCTAssertEqual(r.recognizedProcedures.first?.id, s.procedure, s.id)
            XCTAssertEqual(r.timers.heparin?.purpose, s.heparin, s.id)
            XCTAssertTrue(r.timers.heparin?.doses.isEmpty ?? true, "no drug is written")
            XCTAssertTrue(r.timers.checks.isEmpty, "no timer runs until the second tap")
            XCTAssertEqual(CaseStarters.waiting(s, r, timers: t).count, s.checks.count, s.id)
            CaseStarters.startChecks(s, in: &r, timers: t, now: Date())
            XCTAssertEqual(r.timers.checks.count, s.checks.count, s.id)
            XCTAssertTrue(CaseStarters.waiting(s, r, timers: t).isEmpty, s.id)
        }
    }

    func testAStarterNeverReplacesAHeparinCourse() throws {
        let b = try bundle()
        let s = try XCTUnwrap(b.caseStarters?.starters.first { $0.id == "cabg" })
        var r = PatientRecord()
        r.timers.heparin = HeparinCourse(purpose: "vascular", goal: 250, actEvery: 30)
        CaseStarters.apply(s, to: &r, timers: b.caseTimers)
        XCTAssertEqual(r.timers.heparin?.purpose, "vascular")
    }

    // MARK: Case log

    func testTheLogHoldsNoPatientDetails() throws {
        var r = try record("cabg", age: 71)
        r.devices = [PatientDevice(kind: .teeProbe), PatientDevice(kind: .arterial, placedIntraop: true), PatientDevice(kind: .pac)]
        let e = try XCTUnwrap(CaseLogEntry(r, now: Date(timeIntervalSince1970: 1_797_000_000)))
        XCTAssertTrue(e.cardiac && e.tee && e.arterial)
        XCTAssertFalse(e.pac, "there on arrival, not placed here")
        let keys = Set(try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(e)) as? [String: Any]).keys)
        XCTAssertEqual(keys, ["id", "month", "type", "cardiac", "tee", "blocks", "neuraxial", "arterial", "central", "pac"])
        XCTAssertEqual(e.month.count, 7, "the month, not the day")
        XCTAssertNil(CaseLogEntry(PatientRecord(), now: Date()))
    }

    func testATypedOperationIsLoggedAsOther() throws {
        var r = PatientRecord()
        r.setProcedures([PlannedProcedure(name: "Mr Smith special")])
        XCTAssertEqual(CaseLogEntry(r, now: Date())?.type, "Other")
    }

    func testNothingIsCountedUntilTurnedOn() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "F114CaseLog"))
        d.removePersistentDomain(forName: "F114CaseLog")
        let log = CaseLog(url: nil, defaults: d)
        log.add(try record("cabg"), now: Date())
        XCTAssertTrue(log.entries.isEmpty)
        log.enabled = true
        log.add(try record("cabg"), now: Date()); log.add(try record("cabg"), now: Date()); log.add(try record("tavr"), now: Date())
        XCTAssertEqual(CaseLog.byType(log.entries).map(\.n), [2, 1])
        XCTAssertEqual(CaseLog.csv(log.entries).split(separator: "\n").count, 4)
    }
}
