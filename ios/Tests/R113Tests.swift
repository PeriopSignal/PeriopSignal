import XCTest
@testable import PeriopSignal

/// 1.13 fixes found in the code review: times changed across midnight, whose patient an Undo brings back, and the lists that
/// are now worked out once.
final class R113Tests: XCTestCase {
    private func at(_ h: Int, _ m: Int, day: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    private func edit(_ picked: Date, from original: Date, now: Date) -> Date? {
        HeparinTimeline.resolvedEdit(picked: picked, original: original, now: now)
    }

    /// The control shows hours and minutes on the entry's own day, so a change across midnight has to find its day.
    func testAnEditAcrossMidnightLandsOnTheRightDay() {
        let night = at(0, 30, day: 13)
        XCTAssertEqual(edit(at(0, 5, day: 12), from: at(23, 50, day: 12), now: night), at(0, 5, day: 13), "not a day early")
        XCTAssertEqual(edit(at(23, 55, day: 13), from: at(0, 5, day: 13), now: night), at(23, 55, day: 12), "last evening, not refused")
        XCTAssertEqual(edit(at(23, 40, day: 12), from: at(23, 50, day: 12), now: night), at(23, 40, day: 12))
    }

    func testAnEditWithinTheDayKeepsItsDay() {
        XCTAssertEqual(edit(at(21, 0), from: at(8, 0), now: at(22, 0)), at(21, 0), "a large correction the same day")
        XCTAssertEqual(edit(at(8, 0), from: at(22, 0), now: at(23, 0)), at(8, 0))
        XCTAssertNil(edit(at(21, 0), from: at(8, 0), now: at(20, 0)), "still to come: refused, not taken for yesterday's")
        XCTAssertEqual(edit(at(20, 10), from: at(20, 0), now: at(10, 0, day: 13)), at(20, 10), "an entry of the day before")
        XCTAssertNil(edit(at(9, 45), from: at(9, 0), now: at(9, 30)))
    }

    /// Undo of a Clear or a received patient is another patient; Undo of an edit is not (an open calculator must not reset).
    @MainActor func testUndoSaysWhenThePatientChanged() {
        let s = PatientStore(url: nil)
        s.update(discrete: true) { $0.weightKg = 50 }
        s.update(discrete: true) { $0.ageYears = 40 }
        var epoch = s.patientEpoch
        s.undo()
        XCTAssertEqual(s.patientEpoch, epoch, "an edit")
        s.receive(PatientDemo.record)
        epoch = s.patientEpoch
        s.undo()
        XCTAssertEqual(s.record.weightKg, 50)
        XCTAssertNotEqual(s.patientEpoch, epoch, "a received patient")
        s.clear()
        epoch = s.patientEpoch
        s.undo()
        XCTAssertEqual(s.record.weightKg, 50)
        XCTAssertNotEqual(s.patientEpoch, epoch, "a cleared one")
    }

    func testMedicationsKeepTheirOrderWithinEachGroup() {
        let names = ["metformin", "cefazolin", "metoprolol", "gabapentin", "vancomycin", "lisinopril"]
        let meds = names.map { n in PatientMed(name: n) }
        let ordered = MedicationCatalog.ordered(meds)
        XCTAssertEqual(ordered.count, meds.count)
        for g in MedGroup.allCases {
            XCTAssertEqual(ordered.filter { MedicationCatalog.group(of: $0) == g }.map(\.name),
                           meds.filter { MedicationCatalog.group(of: $0) == g }.map(\.name))
        }
        let groups = ordered.compactMap { m in MedGroup.allCases.firstIndex(of: MedicationCatalog.group(of: m)) }
        XCTAssertEqual(groups, groups.sorted())
    }

    func testStatinsAreStillFoundInTypedMedications() {
        var r = PatientRecord()
        XCTAssertFalse(PatientFunctional.takesStatin(r))
        for (text, takes) in [("Lipitor 40 daily", true), ("on a statin", true), ("nystatin swish", false), ("rosuvastatin, ASA", true), ("metoprolol", false)] {
            r.medications = text
            XCTAssertEqual(PatientFunctional.takesStatin(r), takes, text)
        }
    }

    @MainActor func testListeningTimeIsTheSameWhenAskedAgain() {
        let post = Post(id: "listen-113", date: "2026-12-01", journal: "Anesthesiology", jshort: "Anesth", kind: "RCT", topics: ["general"],
                        headline: "Ketamine 0.5 mg/kg vs. placebo", summary: "", takeHome: ["Less pain at 24 h."],
                        deepDive: "**Methods**\n\n- 200 patients\n- 2 mcg/kg/min", url: "", impact: 1, trialName: "", firstAuthor: "")
        let words = SpeechPlayer.segments(for: post).reduce(0) { $0 + $1.split(separator: " ").count }
        XCTAssertEqual(SpeechPlayer.seconds(for: post), Double(words) / 165 * 60, accuracy: 0.001)
        XCTAssertEqual(SpeechPlayer.seconds(for: post), Double(words) / 165 * 60, accuracy: 0.001)
    }
}
