import Foundation

// MARK: - Quick add
//
// One line, typed or pasted the way a clinician presents a patient ("68M for lap chole, HTN DM2 on insulin, K 5.4 Cr
// 1.6, A-line L radial 20G"), read on the phone into findings to confirm before they are filed. The core is the note
// reader (PatientNote.read); around it this file reads the shorthand a one-liner uses and a note does not: vital signs
// in a row, labs by name and the EMR fishbones, the blood gas, blood products, drips with a bare rate, the planned
// procedure and the intraoperative airway. It routes by tab: on the Intraoperative tab labs become a new intraoperative
// set, drips go to the case's infusions, lines are marked placed in the OR and the airway goes to the airway course; on
// the Preoperative tab the same words go where the note reader puts them.
//
// Safety: a value is read only when the line states it and it is plausible (the LabTest ranges and the note reader's
// vital-sign ranges, with the gas and the panels checked against themselves); what could mean two things is left
// unread. Identifiers are masked before anything is read, so nothing is filed from them. The note reader's inferences
// (an airway from oxygen or a ventilator, diabetes from insulin, sleep apnea from CPAP) are left out: the bar files only
// what the line says. Nothing leaves the phone.

enum QuickAddTab: String, CaseIterable, Hashable {
    case preop, intraop
}

/// Where a quick-add bar sits (1.8.1: on every tab and at the top of every editor page). It decides how the line is
/// read: on the Intraoperative tab and the intraoperative editors as `.intraop` (drips to the case's infusions, blood,
/// fluids and the airway course), everywhere else as `.preop` (drips to Current infusions). The Summary & Handoff tab
/// reads as the Preoperative tab does. An editor page shows the compact bar.
enum QuickAddPlace: Hashable {
    case preopTab, intraopTab, summaryTab
    case editor(intraop: Bool)
    /// The Past Surgical History page's bar (1.10, Ben's notes-img1 bug): an operation typed there is a past operation,
    /// never the planned procedure.
    case pastSurgery

    var tab: QuickAddTab {
        switch self {
        case .intraopTab, .editor(intraop: true): return .intraop
        default: return .preop
        }
    }

    var compact: Bool {
        switch self {
        case .editor, .pastSurgery: return true
        default: return false
        }
    }

    /// The line is read as past surgical history (QuickAdd.read's `surgicalHistory`).
    var surgicalHistory: Bool { self == .pastSurgery }

    /// Where the end of the case is told (1.11, P1-12): the Intraoperative tab and its pages, and Summary & Handoff.
    /// There "extubated" and "remains intubated" are the airway at handoff and "hypotension after induction" an
    /// event; on the Preoperative tab and its pages they are not read ("extubated POD1 last year" is history).
    var handoff: Bool { tab == .intraop || self == .summaryTab }

    /// Where the patient is typed in one line (1.12): the Preoperative tab's own bar. Only there is a lowercase "68m" the age
    /// and sex; on the editor pages' bars and where the case is told, a number and an m or an f is a time or a size.
    var patientLine: Bool { self == .preopTab }
}

/// What a line gives: findings to file, and what is shown but never filed.
struct QuickAddReading: Hashable {
    var findings: [PatientNoteFinding] = []
    /// Recognized but not filed from this tab, with why ("Vital signs · on the Preop tab").
    var skipped: [String] = []
    /// Kinds of identifier found ("a record number"): masked before reading, so nothing is filed from them.
    var identifiers: [String] = []
    /// Ambiguous abbreviations read by their usual meaning or the user's choice (one the context settled is not asked),
    /// after the reader's own questions (QuickAdd.roomAirQuestion), which add nothing until answered.
    var ambiguous: [AmbiguousAbbreviation] = []
    var unknown: [UnknownAbbreviation] = []
    /// What nothing was read from.
    var unread = ""

    var isEmpty: Bool {
        findings.isEmpty && skipped.isEmpty && identifiers.isEmpty && ambiguous.isEmpty && unknown.isEmpty && unread.isEmpty
    }
}

/// One preview chip: a finding (or both halves of a blood pressure), where it goes and what it writes.
struct QuickAddChip: Identifiable, Hashable {
    /// The finding ids and the value: stable while the same value is typed.
    var id: String
    var findings: [PatientNoteFinding]
    /// "History", "Labs", "Intraop".
    var destination: String
    /// "Hypertension, well controlled", "K 5.4 H", "PRBC +2".
    var value: String
    var status: PatientNoteStatus
    var note: String?
    /// The parts of `value` to show in bold red (1.12): an out-of-range lab value, with no H or L after it.
    var marks: [String] = []
    /// The value for VoiceOver when it differs (1.12): a red lab value says "low" or "high".
    var spokenValue: String?
    /// 1.12 (Ben, Nov 12): an optional second choice that is OFF until chosen ("Also start the redose reminder"). The bar starts it
    /// among the chips left out (`QuickAdd.offByDefault`), so a tap puts it on; every other chip is on until a tap leaves it out.
    var offByDefault = false

    var text: String { destination + " · " + value }
    var spokenText: String { destination + " · " + (spokenValue ?? value) }
    var canAdd: Bool { status.canAdd }
    /// "replaces 1.1", "already recorded", or why it cannot be added.
    var statusText: String? {
        switch status {
        case .new: return nil
        case .recorded: return "already recorded"
        case .replaces(let old): return "replaces " + old
        case .conflicts(let why): return why
        }
    }
}

/// The line as it is read: what each reader takes is masked with spaces, lengths kept, so every range stays put.
private struct QuickScan {
    let original: String
    private(set) var text: String
    /// The line with only the patient's identifiers (age, sex, name) masked, before any reader took a lab, a vital or the like:
    /// what stood before a mid-line "for" as typed (1.12), so "Hgb 7.2 for transfusion" is not "the patient, for ...".
    var baseline: String
    /// Ranges a reader read for certain: an abbreviation inside one is not asked about ("7.5 ETT" is a tube).
    var certain: [NSRange] = []

    init(_ s: String) {
        original = s
        text = s
        baseline = s
    }

    mutating func mask(_ r: NSRange) {
        let ns = text as NSString
        guard r.location != NSNotFound, r.location >= 0, r.length > 0, r.location + r.length <= ns.length else { return }
        text = ns.replacingCharacters(in: r, with: String(repeating: " ", count: r.length))
    }

    /// Words masked for the other readers that an event's text keeps (1.11): "after induction" says when a line went
    /// in to the device reader, and when the hypotension happened to the events reader.
    private(set) var kept: [NSRange] = []

    mutating func keep(_ r: NSRange) {
        guard r.location != NSNotFound, r.length > 0, r.location + r.length <= (text as NSString).length else { return }
        kept.append(r)
        mask(r)
    }

    /// The text within a range, with the kept words put back (every mask keeps lengths, so positions line up).
    func restored(_ r: NSRange) -> String {
        let now = text as NSString
        let was = original as NSString
        guard r.location >= 0, r.location + r.length <= now.length, r.length > 0 else { return "" }
        var out = ""
        for i in r.location..<(r.location + r.length) {
            let fromOriginal = kept.contains { NSLocationInRange(i, $0) } && i < was.length
            out.append(Character(UnicodeScalar((fromOriginal ? was : now).character(at: i)) ?? " "))
        }
        return out
    }
}

/// What the readers found.
private struct QuickOut {
    var findings: [PatientNoteFinding] = []
    var skipped: [String] = []
    /// Questions asked the way an ambiguous abbreviation is (SpO₂ without room air written).
    var questions: [AmbiguousAbbreviation] = []
    /// Ambiguous abbreviations whose meaning must be confirmed for its value ("levo 0.1"): the value, by choice key,
    /// and the keys whose choice was made for another value.
    var valueKeys: [String: String] = [:]
    var stale: Set<String> = []
    /// Lab keys already read, with the value filed (a second, different value is asked about).
    var labs: Set<String> = []
    var labValues: [String: Double] = [:]
    /// The asides after past operations on the Past Surgical History bar ("under GA"), reported as not read.
    var asides: [String] = []

    mutating func add(_ f: PatientNoteFinding) {
        guard !findings.contains(where: { $0.id == f.id }) else { return }
        findings.append(f)
    }

    mutating func skip(_ s: String) {
        if !skipped.contains(s) { skipped.append(s) }
    }
}

private struct QuickContext {
    var tab: QuickAddTab
    var record: PatientRecord
    var now: Date
    var abbreviations: [AbbreviationMatch]
    var choices: [String: String]
    /// The intraoperative lab set this line's labs go into.
    var setID: UUID

    func abbreviation(at r: NSRange) -> AbbreviationMatch? {
        abbreviations.first { NSIntersectionRange($0.range, r).length > 0 }
    }

    /// Whether an ambiguous abbreviation at the range is read as this meaning (true where there is none). With
    /// `confirmed`, the context or the user must have picked it: its usual meaning alone is not enough ("levo").
    func means(_ id: String, at r: NSRange, confirmed: Bool = false) -> Bool {
        guard let a = abbreviation(at: r), a.isAmbiguous else { return !confirmed }
        guard a.meaning?.id == id else { return false }
        return !confirmed || a.fromContext || choices[a.choiceKey ?? ""] != nil
    }
}

/// A drip whose rate, written without a unit, gets one "by size": the Reference table's unit for a number in its
/// usual range; the weight-based unit for one that fits only that; none for one that could be either (added as
/// written); and nothing at all for one that fits no unit. Ranges are tried in that order, so a shared boundary goes
/// to the earlier one ("epi 2" is 2 mcg/min, "epi 1" is added as written).
struct QuickDrip {
    enum Fit: Equatable { case unit(String), asTyped, none }

    /// As the record names it ("epinephrine").
    let drug: String
    /// Its InfusionDrug id in reference.json.
    let reference: String
    /// The Reference table's unit ("mcg/min"), for a number in `usual`.
    let unit: String
    let usual: ClosedRange<Double>
    /// Numbers that could be in either unit, or that are larger than usual but could be another rate: as written.
    let overlap: ClosedRange<Double>?
    /// Numbers that fit only the weight-based unit (`unit` per kg).
    let perKg: ClosedRange<Double>?
    /// Read with a bare number; the others need "gtt", "drip", "infusion", "at" or "@".
    let bare: Bool
    /// The meaning an ambiguous alias must be read as, and whether the context or the user must have chosen it.
    let meaning: String?
    let confirm: Bool
    /// Group 1 the alias, group 2 the word that marks an infusion, group 3 the rate (with no unit after it).
    let rx: NoteRx

    init(_ drug: String, _ reference: String, _ aliases: String, unit: String, usual: ClosedRange<Double>, overlap: ClosedRange<Double>? = nil,
         perKg: ClosedRange<Double>? = nil, bare: Bool = true, meaning: String? = nil, confirm: Bool = false) {
        self.drug = drug
        self.reference = reference
        self.unit = unit
        self.usual = usual
        self.overlap = overlap
        self.perKg = perKg
        self.bare = bare
        self.meaning = meaning
        self.confirm = confirm
        rx = NoteRx(#"(?<![A-Za-z0-9])(?<![A-Za-z]-)("# + aliases + #")(?![A-Za-z0-9])\s*(?:((?:gtt|drip|infusion)s?\b\s*(?:(?:running at|at|of)\b|@)?|at\b|@)\s*|[=:]\s*)?(\d*\.\d+|\d+)(?![\d.:]|,\d|\s*[-–]\s*\d|\s*(?:mcg|mg|ug|µg|units?|u|ml|%|g|meq|ng|mmol)\b|\s*(?:kg|lbs?|cm|mm|mmhg|cc|l|lpm|bpm|yo|y/o|years?|yrs?|wks?|weeks?|days?|d|h|hrs?|hours?|mins?|minutes?|s|secs?|amps?|ampules?|vials?)\b|\s*[x×](?!\s*\d+\s*(?:days?|d|weeks?|wks?|months?|mos?|years?|yrs?|hours?|hrs?|h)\b)|\s*/)"#)
    }

    /// The weight-based unit: "mcg/min" per kg is "mcg/kg/min".
    var perKgUnit: String { unit.replacingOccurrences(of: "/min", with: "/kg/min") }

    /// The units a number in the overlap could be.
    var overlapUnits: [String] { perKg == nil ? [unit] : [unit, perKgUnit] }

    func fit(_ v: Double) -> Fit {
        if usual.contains(v) { return .unit(unit) }
        if let o = overlap, o.contains(v) { return .asTyped }
        if let k = perKg, k.contains(v) { return .unit(perKgUnit) }
        return .none
    }
}

enum QuickAdd {
    /// The review group for what goes to the case itself: intraoperative labs, blood, drips and the airway course.
    static let intraop = "Intraoperative"
    static let sections = PatientNote.sections + [intraop]

    /// Longer than a line (over about 200 characters, or several lines): the full review reads it instead.
    static func isLong(_ text: String) -> Bool {
        let lines = text.split(whereSeparator: { $0.isNewline }).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return text.count > 200 || lines.count > 1
    }

    static func placeholder(_ tab: QuickAddTab) -> String {
        tab == .intraop ? intraopPlaceholders[0] : "68M for lap chole, HTN, K 5.4, A-line"
    }

    /// The example in the bar: the tab's, and on Summary & Handoff one that reads there.
    static func placeholder(_ place: QuickAddPlace) -> String {
        if place == .pastSurgery { return pastSurgeryPlaceholder }
        return place == .summaryTab ? "K 5.4, norepi 0.05, A-line" : placeholder(place.tab)
    }

    /// The Intraoperative tab's examples (1.11, P1-12), in the order the case goes: drips, blood and fluids first; then
    /// the end of the case ("extubated, to PACU"); then an event. Each reads on that tab with nothing left unread.
    static let intraopPlaceholders = ["norepi 0.05, PRBC 2, EBL 500", "extubated, to PACU", "hypotension after induction, EBL 500"]

    /// The example for the record as it stands: on the Intraoperative tab the examples rotate with the case
    /// (intraopExample), so the bar suggests what is still to type; elsewhere the place's example.
    static func placeholder(_ place: QuickAddPlace, record r: PatientRecord?) -> String {
        guard place.tab == .intraop, let r else { return placeholder(place) }
        return intraopPlaceholders[intraopExample(r)]
    }

    /// Which Intraoperative example fits the case: 0 before anything of the case is recorded; 1 once a drip, blood,
    /// fluids or the airway course are, until the airway at handoff or the disposition is; 2 after that.
    static func intraopExample(_ r: PatientRecord) -> Int {
        let started = !r.infusions.isEmpty || !r.fluids.isEmpty || r.intubation != nil || r.mask != nil
            || !r.tube.trimmingCharacters(in: .whitespaces).isEmpty
        let ended = r.airwayAtEnd != nil || r.disposition != nil
        return !started ? 0 : (!ended ? 1 : 2)
    }
    /// Short enough for the compact one-line bar at 375 pt, with both date forms (a year; a month and year).
    static let pastSurgeryPlaceholder = "CABG ×3 2015, R TKA 06/2019"
    /// The Previous Intrathoracic Surgery page's example (review 1.10: the PSH one offered a knee replacement there): two
    /// operations that opened the chest, with both date forms, as short as the PSH one.
    static let intrathoracicPlaceholder = "CABG ×3 2015, R VATS 06/2019"

    /// The questions the reader asks itself ("SpO₂ 95% · room air?", "PRBC 2 · given?") and the infusion reader's
    /// (InfusionEntry: "drug:<word>", "unit:<drugID>:<rate>"), as opposed to an abbreviation's meaning: nothing is added
    /// from one until it is answered.
    static func isQuestion(_ id: String) -> Bool {
        id.hasPrefix("quick:") || id.hasPrefix("drug:") || id.hasPrefix("unit:")
    }

    // MARK: Reading

    /// The findings a line gives on a tab. `record` is the patient as it stands (for the intraoperative airway and
    /// the blood totals); `abbreviations` and `choices` are the user's own and the meanings chosen, as for a note.
    ///
    /// `surgicalHistory` (1.10): the bar on the Past Surgical History page. Until 1.10 that bar read a line the way the
    /// Preoperative tab's does, where an operation opening the line is the planned procedure, so "tonsillectomy" typed
    /// there offered to replace the planned AVR (Ben's notes-img1). There, an operation is read as past surgery only
    /// (PastSurgeryNote, as a "PSH:" section's lines are, with its date), the planned procedure and its anesthetic are
    /// never read, and the rest of the line (labs, history) reads as on the Preoperative tab.
    ///
    /// `handoff` (1.11, P1-12): the bar sits where the end of the case is told (QuickAddPlace.handoff: the Intraoperative
    /// tab, which sets it by itself, and Summary & Handoff). There "extubated", "remains intubated" and "LMA out" are
    /// the airway at handoff and an event ("hypotension after induction") goes to Events; on the Preoperative tab they
    /// are not read.
    static func read(_ line: String, record: PatientRecord, tab: QuickAddTab, now: Date = Date(),
                     abbreviations user: [String: String] = [:], choices: [String: String] = [:],
                     surgicalHistory: Bool = false, handoff: Bool = false, patientLine: Bool = true, cardioPage: CardioStudy? = nil) -> QuickAddReading {
        let one = line.components(separatedBy: .newlines).joined(separator: " ")
        var s = QuickScan(one)
        var reading = QuickAddReading()
        reading.identifiers = PatientNote.identifiers(one, now: now)
        for r in identifierRanges(one, now: now) { s.mask(r) }
        s.baseline = s.text
        let base = s.text
        let abbreviations = MedAbbreviations.scan(base, user: user, choices: choices)
        let c = QuickContext(tab: tab, record: record, now: now, abbreviations: abbreviations, choices: choices, setID: UUID())
        var out = QuickOut()
        let handoff = handoff || tab == .intraop
        // 1.12 follow-up: an antibiotic given in the case (read on the Intraoperative side only), filed after the blood and
        // fluids of the same line, so the dose carries the blood loss it was given at.
        var antibiotics: [PatientNoteFinding] = []

        if surgicalHistory { readPastSurgery(&s, c, &out) }
        // The airway at handoff (1.11) before the airway course, whose device words would take the "LMA" of "LMA out".
        if handoff { readAirwayAtEnd(&s, c, &out) }
        if tab == .intraop {
            readAirway(&s, c, &out)
            // "A-line pre-induction" on the Intraoperative tab says when it went in, not that it is still to come. Kept
            // for the events reader, whose "hypotension after induction" says when it happened.
            for m in inductionTiming.all(s.text) { s.keep(m.range) }
            let given = IntraopAntibiotic.read(s.text, record: record, now: now)
            for range in given.ranges { s.mask(range) }
            antibiotics = given.findings
            // Heparin given in the case ("heparin 26000 at 0810"), recorded in Heparin & ACT's log; an infusion, a rate, subcutaneous
            // heparin and the rest are declined and stay in the line for the readers that take them.
            let heparin = IntraopHeparin.read(s.text, record: record, now: now)
            for range in heparin.ranges { s.mask(range) }
            antibiotics += heparin.findings
        }
        // 1.11: the disposition from any tab; the ECG, the stress test and the cardiac answers are the preoperative
        // workup (on the Intraoperative tab they are set aside, as the history is).
        if !surgicalHistory {
            readDisposition(&s, c, &out, preopPlace: !handoff)
            // In the order a workup line is told: the ECG, the answers, then the test.
            if tab == .preop { readECG(&s, c, &out) }
            readCardiacAnswers(&s, c, &out)
            readStressTest(&s, c, &out)
            // 1.12 follow-up (Ben, Nov 18): the cardiopulmonary tests, read behind their own cue (or on their own page): where the
            // case is told, these words are the intraoperative exam or events.
            if tab == .preop && !handoff { readCardio(&s, c, &out, page: cardioPage) }
        }
        readFishbone(&s, c, &out)
        readGas(&s, c, &out)
        readCBC(&s, c, &out)
        readVitals(&s, c, &out)
        if tab == .intraop {
            readBlood(&s, c, &out)
            readFluids(&s, c, &out)
            for f in antibiotics { out.add(f) }
        }
        readLabs(&s, c, &out)
        readDrips(&s, c, &out)
        readMarkedDrips(&s, c, &out)
        // Events (1.11) after the numbers, so "bleeding EBL 1200" keeps its blood loss; the timing words kept above are
        // put back in the event's text. On Summary & Handoff, which otherwise reads as the Preoperative tab, only a piece
        // that says when or how it happened is an event; "hypertension" there is the history it was in 1.10. On either
        // place a piece that says it is history or an allergy stays with the note reader (isEvent).
        if handoff { readEvents(&s, c, &out, strict: tab == .preop, typed: withLineBreaks(base, from: line)) }
        // The mid-line "for" (1.12) is read where the plan is told, not on the Summary & Handoff bar: "back to OR for mediastinal
        // exploration" there is the handoff, and must not offer to replace the case's procedure.
        if !surgicalHistory { readProcedure(&s, c, &out, midLineFor: !handoff) }

        // The note reader on what is left; a meaning chosen for another value ("levo" chosen at 0.1, now 0.2) is not used.
        let fresh = choices.filter { !out.stale.contains($0.key) }
        if tab == .intraop { for m in placedTiming.all(s.text) { s.mask(m.range) } }
        // The lowercase "68m" is the patient on the Preoperative tab's own bar only (`patientLine`): elsewhere a number and an m is a time.
        let note = PatientNote.read(s.text, now: now, abbreviations: user, choices: fresh, askRoomAir: false, typed: s.baseline,
                                    lowerPatient: patientLine && tab == .preop && !handoff && !surgicalHistory)
        let mine = Set(out.findings.map(\.id))
        for f in note.findings where !mine.contains(f.id) && !inferred(f) { route(f, one, c, &out) }
        // Its questions about two values of a lab ("Cr: 0.9 or 1.6?"), unless one is asked here already.
        // And the aorta's: a dissection with no type, a bare "TAA".
        // And the procedure's: a bare Bentall's valve.
        for q in note.ambiguous where (q.id.hasPrefix(PatientNote.labQuestionPrefix) || q.id.hasPrefix("quick:aorta:")
                                        || (q.id.hasPrefix("quick:procedure:") && !surgicalHistory))
            && !out.questions.contains(where: { $0.id == q.id }) {
            out.questions.append(q)
        }
        if !surgicalHistory { readPlan(base, c, &out) }

        var rank: [String: Int] = [:]
        for (i, sec) in sections.enumerated() { rank[sec] = i }
        reading.findings = Array(out.findings.enumerated()).sorted { a, b in
            let ra = rank[a.element.section] ?? 99
            let rb = rank[b.element.section] ?? 99
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
        reading.skipped = out.skipped
        reading.unknown = note.unknown
        let certain = s.certain
        let asked = abbreviations.filter { m in
            m.isAmbiguous && !certain.contains(where: { NSIntersectionRange($0, m.range).length > 0 })
                && (!m.fromContext || choices[m.choiceKey ?? ""] != nil)
        }
        reading.ambiguous = out.questions + MedAbbreviations.ambiguous(asked, in: base).map { a in
            var x = a
            if let v = out.valueKeys[a.id] { x.valueKey = v }
            return x
        }
        reading.unread = asTyped(([note.other, note.previous] + out.asides).filter { !$0.isEmpty }.joined(separator: "; "), s.text,
                                 user: user, choices: fresh)
        return reading
    }

    private static let fullNumericDate = NoteRx(#"^\d{1,2}[/.-]\d{1,2}[/.-](?:19|20)\d{2}$"#)

    /// 1.12 (Ben: a day in dates): a numeric date with a day ("6/14/2015") is an identifier, unless it is the date of an event the
    /// app records with a day: a past operation or a stress test told in the same piece of the line (the stretch between commas
    /// and semicolons). Never a date of birth, a lab draw, a vital sign, today's date or a later one, an impossible date, or a
    /// piece that tells no operation or stress test: those stay identifiers, which are blanked before anything is read.
    static func isEventDate(_ range: NSRange, in text: String, now: Date) -> Bool {
        let ns = text as NSString
        guard range.location >= 0, range.location + range.length <= ns.length else { return false }
        let matched = ns.substring(with: range)
        guard fullNumericDate.first(matched) != nil, let date = PatientMonthYear.parse(matched, now: now), let day = date.calendarDate(),
              day < Calendar.current.startOfDay(for: now) else { return false }
        let breaks = CharacterSet(charactersIn: ",;\n")
        func isBreak(_ i: Int) -> Bool { UnicodeScalar(ns.character(at: i)).map { breaks.contains($0) } ?? false }
        var lo = range.location, hi = range.location + range.length
        while lo > 0, !isBreak(lo - 1) { lo -= 1 }
        while hi < ns.length, !isBreak(hi) { hi += 1 }
        let piece = ns.substring(with: NSRange(location: lo, length: hi - lo))
        if PastSurgeryNote.notSurgeryDateRx.first(piece) != nil { return false }
        return PastSurgeryNote.surgicalRx.first(piece) != nil || PastSurgeryNote.chestRx.first(piece) != nil
            || PastSurgeryNote.shorthandRx.first(piece) != nil || PastSurgeryNote.cardiacWordsRx.first(piece) != nil
            || stressCue.first(piece) != nil
    }

    /// Every pattern, for the test that each one compiles.
    static var allPatterns: [NoteRx] {
        var out = [recordTail, dateTail, fullNumericDate, nameTail, surnameTail, titleRx, roomAirWords, pieceNegation, vitaminBefore, fibBefore, bmpRx, cbcRx,
                   gasRx, gasWord, venousGas, gasLabel, bpRx, notBPBefore, vHR, vSpO2, vPercent, vRoomAir, vOxygen, vRR, vTemp, vBareTemp, vBare,
                   bloodBefore, bloodAfter, cellSaverAfter, cellSaverBefore, notGiven, offAfter, plannedLead, lineLead, lastFor, urgencyWord,
                   pastWords, detailWord, tubeRx, dltRx, gradeRx, gradeNotBefore, airwayContext, maskGradeRx, maskEaseRx, intubationEaseRx,
                   attemptsRx, inductionTiming, placedTiming, bolusCue, notDrip, ordinalAfter, ordinalBefore, notGivenAfter, beforeCase, totalWord, cellSaverWord,
                   cellSaverReturned, processedAfter, givenWord, unsureCue, clauseEnd, ofAfter, ofBefore, unitWordBefore, bloodJoin,
                   bloodHarmlessPhrase, asPlanned, bloodToken, doseAfter, doseBefore, trendAfter, earlierBefore, preopBefore, nowAfter, hemolyzed, cbcLabel,
                   gasTrend, gradeNotAfter, standbyAfter, standbyBefore, viewAfter, phraseEnd, scoreBefore, laryngoscopeAfter, laryngoscopeWord, maskCue, scheduleCue, codeCue, inductionCue, tivaCue, trendStop, venousWord, unitNumber,
                   productWord, countWord, totalBefore, totalAfter, statedTotal, techniqueWord, aortaHistoryLead, rupturedAAA]
        out += labAliases.map(\.rx) + dripUnits.map(\.rx) + airwayDevices.map { $0.0 }
        out += fluidAfter + fluidBefore + [dripMark, lmaRx]
        out += [forIntro, introWord, notPlannedBefore, durationFirst]
        out += patterns111
        out += CardioText.allPatterns
        return out
    }

    // MARK: Identifiers

    /// Where the identifiers PatientNote.identifiers warns about sit in the line, with the value after a cue ("MRN
    /// 12345", "DOB 1/2/1950", "name is Jane Doe"), so the reading can mask them.
    static func identifierRanges(_ text: String, now: Date = Date()) -> [NSRange] {
        let ns = text as NSString
        var out: [NSRange] = []
        for (kind, rx) in PatientNote.identifierRules {
            for m in rx.all(text) {
                // 1.12: a full date typed with a past operation or a stress test is that event's date (the field takes a day
                // now), not an identifier: it is left for the readers.
                if kind == "a date", isEventDate(m.range, in: text, now: now) { continue }
                var r = m.range
                let matched = ns.substring(with: r)
                let tail: NoteRx?
                switch kind {
                case "a record number": tail = matched.allSatisfy(\.isNumber) ? nil : recordTail
                // A date already whole, or "born" to the end of the clause: nothing more.
                case "a date": tail = matched.first?.isNumber == true || matched.last?.isNumber == true || matched.lowercased().hasPrefix("born") ? nil : dateTail
                // "Mr Smith": one more name; "name is", "patient name": the name after it; a header ("Patient - Jane Doe")
                // already holds the words after it.
                case "a name":
                    if titleRx.first(matched) != nil {
                        tail = surnameTail
                    } else {
                        tail = ["name is", "named", "patient name", "pt name"].contains(matched.lowercased()) ? nameTail : nil
                    }
                default: tail = nil
                }
                if let tail, let t = tail.first(ns.substring(from: r.location + r.length)) {
                    r.length += t.range.length
                }
                out.append(r)
            }
        }
        return out
    }

    private static let recordTail = NoteRx(#"^[\s:#=.]*[A-Za-z]{0,3}[-\d]{3,}"#)
    private static let dateTail = NoteRx(#"^[\s:=]*(?:\d{1,2}[/.-]\d{1,2}[/.-]\d{2,4}|\d{4}-\d{1,2}-\d{1,2}|[A-Za-z]{3,9}\.?\s+\d{1,2},?\s+\d{2,4}|\d{1,2}(?:st|nd|rd|th)?\s+[A-Za-z]{3,9}\.?,?\s+\d{2,4})"#)
    /// After "name is": a word, and up to two more that are capitalized (not an abbreviation such as "HTN").
    private static let nameTail = NoteRx(#"^[\s:=]*[A-Za-z][A-Za-z'’-]*(?:\s+[A-Z][a-z'’-]+){0,2}"#, caseSensitive: true)
    /// After "Mr Smith": one more name ("Mr John Smith").
    private static let surnameTail = NoteRx(#"^\s+[A-Z][A-Za-z'’-]*[a-z][A-Za-z'’-]*"#, caseSensitive: true)
    private static let titleRx = NoteRx(#"^(?:Mr|Mrs|Ms|Miss|Mx)\b"#, caseSensitive: true)

    // MARK: The note reader's findings

    /// Findings the note reader infers rather than reads, left out of the bar.
    private static func inferred(_ f: PatientNoteFinding) -> Bool {
        guard let n = f.note else { return false }
        switch f.id {
        case "problem:insulin", "problem:osa": return n.hasPrefix("From the ")
        case "airway": return n.hasPrefix("From the ") || n == "On room air." || n == "Breathing on their own with oxygen."
        default: return false
        }
    }

    static let vitalsElsewhere = "Vital signs · the preoperative baseline, on the Preop tab"
    static let arrivalElsewhere = "Airway, ventilator and oxygen on arrival · on the Preop tab"
    static let historyElsewhere = "History, exam, symptoms and home medicines · on the Preop tab"

    /// The preoperative history, assessment and home medicines: never filed from what happens in the OR ("new AF after
    /// bypass", "metoprolol 5 mg IV").
    private static func preoperativeOnly(_ change: PatientNoteChange) -> Bool {
        switch change {
        case .problem, .aneurysm, .valve, .prosthesis, .pulmHtn, .cardiacSurgery, .pastSurgery, .lhcResult, .homeO2, .problemNote, .detail, .noHistory, .smoking, .medFlag, .medications, .symptom, .acute, .mets, .frail, .otherHistory, .anesthesiaHistory,
             .anesthesiaNotes, .dentition, .airwaySign, .mallampati,
             // 1.11: the preoperative ECG, stress test and cardiac answers.
             .ecg, .stressTest, .cardiacAnswer,
             // 1.12 (note 7): the preoperative echo's valve finding.
             .echoValve,
             // 1.12 follow-up (Ben, Nov 18): the cardiopulmonary tests.
             .cardio:
            return true
        default:
            return false
        }
    }

    private static func route(_ f: PatientNoteFinding, _ line: String, _ c: QuickContext, _ out: inout QuickOut) {
        var f = f
        if c.tab == .intraop, preoperativeOnly(f.change) { return out.skip(historyElsewhere) }
        switch f.change {
        case .procedure:
            // The bar reads the planned procedure itself.
            return
        case .vital(let k, let v):
            guard c.tab == .preop else { return out.skip(vitalsElsewhere) }
            if k == "spo2" {
                if f.note == PatientNote.roomAirUnstated {
                    f.note = nil
                    return addSpO2(f, v, roomAir: roomAirStated(line, c), c, &out)
                }
                if f.note != nil { return out.skip(oxygenNotice(v)) }
                return addSpO2(f, v, roomAir: true, c, &out)
            }
            out.add(f)
        case .lab(let k, let v):
            addLab(k, v, c, &out)
        case .infusion(let drug, let rate):
            // Written as an infusion without a unit ("phenylephrine infusion at 50"): the unit by size, else as written.
            if let d = dripUnits.first(where: { $0.drug == drug }), let r = dripRate(rate, d, marked: true) {
                return out.add(infusionFinding(drug, r.rate, c, note: r.note))
            }
            out.add(c.tab == .intraop ? infusionFinding(drug, rate, c, note: f.note) : f)
        case .devices(let ds):
            if c.tab == .intraop {
                f.change = .devices(ds.map { d -> PatientDevice in
                    var x = d
                    x.placedIntraop = true
                    return x
                })
            }
            out.add(f)
        case .currentAirway, .vent, .oxygen:
            guard c.tab == .preop else { return out.skip(arrivalElsewhere) }
            out.add(f)
        default:
            out.add(f)
        }
    }

    private static let roomAirWords = NoteRx(#"\broom air\b"#)

    private static func roomAirStated(_ line: String, _ c: QuickContext) -> Bool {
        roomAirWords.first(line) != nil || c.abbreviations.contains(where: { $0.key == "RA" && $0.meaning?.id == "ra-air" })
    }

    /// The question a saturation without "room air" or "RA" is asked, in the menu an ambiguous abbreviation has
    /// ("SpO₂ 95% · room air?"); the answer is kept in `choices` under this id, with the value it was given for.
    static let roomAirQuestion = PatientNote.roomAirQuestion
    static let roomAirAnswer = PatientNote.roomAirAnswer
    static let oxygenAnswer = PatientNote.oxygenAnswer

    private static func oxygenNotice(_ v: Double) -> String { "SpO₂ " + NumText.short(v) + "% on oxygen · the field is SpO₂ on room air" }

    /// The field is SpO₂ on room air: filed when the line says room air, or once the user answers room air. On oxygen,
    /// or not answered, nothing goes into it.
    private static func addSpO2(_ f: PatientNoteFinding, _ v: Double, roomAir: Bool, _ c: QuickContext, _ out: inout QuickOut) {
        if roomAir { return out.add(f) }
        let asked = PatientNote.roomAir(v, c.choices)
        let answer = asked.answer
        if !out.questions.contains(where: { $0.id == roomAirQuestion }) { out.questions.append(asked.question) }
        if answer == roomAirAnswer {
            out.add(f)
        } else if answer == oxygenAnswer {
            out.skip(oxygenNotice(v))
        }
    }

    /// What nothing was read from, as typed: an ambiguous abbreviation that neither the context nor the user settled
    /// is shown as written, not as the meaning the note reader tried ("levo 0.1", not "norepinephrine 0.1").
    private static func asTyped(_ leftover: String, _ text: String, user: [String: String], choices: [String: String]) -> String {
        guard !leftover.isEmpty else { return leftover }
        var out = leftover
        let typed = text.lowercased()
        for m in MedAbbreviations.scan(text, user: user, choices: choices) {
            guard m.isAmbiguous, !m.fromContext, choices[m.choiceKey ?? ""] == nil, let reading = m.meaning?.reading,
                  !typed.contains(reading.lowercased()) else { continue }
            let rx = NoteRx(#"(?<![A-Za-z])"# + NSRegularExpression.escapedPattern(for: reading) + #"(?![A-Za-z])"#)
            guard let hit = rx.first(out) else { continue }
            out = (out as NSString).replacingCharacters(in: hit.range, with: m.token)
        }
        return out
    }

    // MARK: Helpers

    private static func group(_ m: NSTextCheckingResult, _ i: Int, _ s: String) -> String? {
        guard i < m.numberOfRanges else { return nil }
        let r = m.range(at: i)
        guard r.location != NSNotFound else { return nil }
        return (s as NSString).substring(with: r)
    }

    private static func number(_ m: NSTextCheckingResult, _ i: Int, _ s: String) -> Double? {
        group(m, i, s).flatMap { num($0) }
    }

    /// A typed number: "1.1", "96,000", "−6".
    static func num(_ t: String) -> Double? {
        var v = t.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: " ", with: "")
        if v.range(of: #"^-?\d{1,3}(?:,\d{3})+$"#, options: .regularExpression) != nil { v = v.replacingOccurrences(of: ",", with: "") }
        guard let d = Double(v), d.isFinite else { return nil }
        return d
    }

    private static func shifted(_ r: NSRange, _ by: Int) -> NSRange { NSRange(location: r.location + by, length: r.length) }

    /// The text with a pattern's matches taken out, trimmed.
    private static func stripped(_ rx: NoteRx, _ s: String) -> String {
        let out = rx.re?.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "") ?? s
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// The comma- or semicolon-separated part of the line around a range.
    private static func pieceRange(_ r: NSRange, in s: String) -> NSRange {
        let ns = s as NSString
        var a = r.location
        var b = r.location + r.length
        while a > 0, ns.character(at: a - 1) != 44, ns.character(at: a - 1) != 59 { a -= 1 }
        while b < ns.length, ns.character(at: b) != 44, ns.character(at: b) != 59 { b += 1 }
        return NSRange(location: a, length: b - a)
    }

    /// The part of its piece before a range, and after it.
    private static func around(_ r: NSRange, in s: String) -> (before: String, after: String) {
        let ns = s as NSString
        let p = pieceRange(r, in: s)
        let before = ns.substring(with: NSRange(location: p.location, length: r.location - p.location))
        let end = r.location + r.length
        let after = ns.substring(with: NSRange(location: end, length: p.location + p.length - end))
        return (before, after)
    }

    /// "no", "held", "off" before a value in its piece: not read.
    private static let pieceNegation = NoteRx(#"\b(?:no|not|non|denies|without|w/o|never|held|holding|off|stopped|weaned|d/c'?d|discontinued|declined|refused)\b"#)

    /// Where one sentence ends and the next begins inside a comma piece ("No events. Extubated to PACU").
    private static let sentenceBreak = NoteRx(#"[.!?]\s+(?=\S)"#)
    /// The text before a word, cut to its own sentence: a "no" in the sentence before does not negate it.
    private static func sameSentence(_ before: String) -> String {
        guard let last = sentenceBreak.all(before).last else { return before }
        return (before as NSString).substring(from: last.range.location + last.range.length)
    }
    /// The sentence around a range, inside its comma piece.
    private static func sentenceRange(_ r: NSRange, in s: String) -> NSRange {
        let ns = s as NSString
        let p = pieceRange(r, in: s)
        var a = p.location
        var b = p.location + p.length
        let before = ns.substring(with: NSRange(location: a, length: r.location - a))
        if let last = sentenceBreak.all(before).last { a += last.range.location + last.range.length }
        let end = r.location + r.length
        let after = ns.substring(with: NSRange(location: end, length: b - end))
        if let first = sentenceBreak.first(after) { b = end + first.range.location }
        return NSRange(location: a, length: b - a)
    }
    /// The text with a pattern's matches replaced by a space each.
    private static func spaced(_ rx: NoteRx, _ s: String) -> String {
        rx.re?.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length), withTemplate: " ") ?? s
    }

    // MARK: Labs

    /// The preoperative labs screen's keys (the troponin's 99th percentile is not a patient value).
    private static let preopLabKeys = Set(PatientLabs.catalog.map(\.key)).subtracting(["troponin99", "troponin"])

    /// "K 5.4", "Hb 9.1", "pH 7.29": a value as the review chip shows it. 1.12 (Ben): an out-of-range value is bold red with no
    /// H or L after it (the chip's `marks`); `labSpoken` is the VoiceOver form.
    static func labText(_ key: String, _ v: Double, sex: PatientSex?) -> String {
        guard let t = PatientLabs.test(key) else { return key + " " + NumText.short(v) }
        return t.short + " " + t.format(v)
    }

    /// "K 5.4, high": the same for VoiceOver.
    static func labSpoken(_ key: String, _ v: Double, sex: PatientSex?) -> String {
        let word = PatientLabs.flag(key, v, sex: sex).word
        return labText(key, v, sex: sex) + (word.isEmpty ? "" : ", " + word)
    }

    /// The chip's red parts and its VoiceOver words, for a lab finding; nil for any other.
    private static func labMarks(_ f: PatientNoteFinding, _ r: PatientRecord) -> (marks: [String], spoken: String)? {
        switch f.change {
        case .lab(let k, let v):
            return (PatientLabs.flag(k, v, sex: r.sex).isAbnormal ? [labText(k, v, sex: r.sex)] : [], labSpoken(k, v, sex: r.sex))
        case .intraopLabs(let set):
            let keys = IntraopLabs.keys.filter { set.values[$0] != nil }
            let marks = keys.compactMap { k -> String? in
                guard let v = set.values[k] else { return nil }
                return PatientLabs.flag(k, v, sex: r.sex).isAbnormal ? labText(k, v, sex: r.sex) : nil
            }
            return (marks, keys.compactMap { k in set.values[k].map { labSpoken(k, $0, sex: r.sex) } }.joined(separator: ", "))
        default:
            return nil
        }
    }

    private static func labLabel(_ t: LabTest, _ v: Double) -> String {
        t.label + " " + t.format(v) + (t.unit.isEmpty ? "" : (t.unit == "%" ? "%" : " " + t.unit))
    }

    /// A lab value read from the line, to the record's labs (Preop) or a new intraoperative set (Intraop).
    private static func addLab(_ key: String, _ v: Double, _ c: QuickContext, _ out: inout QuickOut, note: String? = nil) {
        let k = c.tab == .intraop && key == "hco3" ? "hco3a" : key
        guard PatientLabs.isPlausible(k, v), PatientLabs.test(k) != nil else { return }
        if out.labs.contains(k) {
            // A second value for the same test (a panel and a name, or the name twice): asked, nothing filed until then.
            guard let old = out.labValues[k] else { return askLab(k, [v], c, &out) }
            guard old != v else { return }
            return askLab(k, [old, v], c, &out)
        }
        out.labs.insert(k)
        out.labValues[k] = v
        fileLab(k, v, c, &out, note: note)
    }

    /// Two values of a test, neither marked current: "Cr: 0.9 or 1.6?", filed once one is chosen.
    private static func askLab(_ k: String, _ values: [Double], _ c: QuickContext, _ out: inout QuickOut) {
        // A test this tab does not file: the notice, no question.
        guard c.tab == .preop ? preopLabKeys.contains(k) : IntraopLabs.keys.contains(k) else {
            if let v = values.first { fileLab(k, v, c, &out, note: nil) }
            return
        }
        let id = PatientNote.labQuestionPrefix + k
        var all = out.questions.first(where: { $0.id == id }).map { q in q.options.compactMap { Double($0.text) } } ?? []
        if let filed = out.labValues[k], !all.contains(filed) { all.append(filed) }
        for v in values where !all.contains(v) { all.append(v) }
        out.labs.insert(k)
        out.labValues[k] = nil
        out.questions.removeAll { $0.id == id }
        out.findings.removeAll { $0.id == "lab:" + k || $0.id == "intraop-lab:" + k }
        let asked = PatientNote.labChoice(k, all, c.choices)
        out.questions.append(asked.question)
        if let v = asked.value { fileLab(k, v, c, &out, note: nil) }
    }

    private static func fileLab(_ k: String, _ v: Double, _ c: QuickContext, _ out: inout QuickOut, note: String?) {
        guard let t = PatientLabs.test(k) else { return }
        switch c.tab {
        case .preop:
            guard preopLabKeys.contains(k) else { return out.skip(t.short + " " + t.format(v) + " · an intraoperative lab, on the Intraop tab") }
            out.add(PatientNoteFinding(id: "lab:" + k, section: PatientNote.Part.labs, label: labLabel(t, v), change: .lab(k, v), note: note))
        case .intraop:
            guard IntraopLabs.keys.contains(k) else { return out.skip(t.short + " " + t.format(v) + " · not an intraoperative lab") }
            var set = IntraopLabSet(time: c.now, values: [k: v])
            set.id = c.setID
            out.add(PatientNoteFinding(id: "intraop-lab:" + k, section: intraop, label: labLabel(t, v), change: .intraopLabs(set), note: note))
        }
    }

    /// Labs by name, each alias with the key it fills. "co2" is the bicarbonate of a preoperative panel; "bd" a base
    /// deficit, read as a negative base excess.
    private static let labAliases: [(key: String, rx: NoteRx)] = labAliasList.map { (key: $0.0, rx: NoteRx(#"(?<![A-Za-z0-9])(?:"# + $0.1 + #")(?![A-Za-z0-9])"# + labValue)) }

    /// The short names in capitals always; in small letters (1.14: the bar does not capitalize, so "k 4.1" is how it is typed) only
    /// before a number written as that test's results are ("k 4.1", "na 138", "act 480"), never "k 10" or "be 5".
    private static let labAliasList: [(String, String)] = [
        ("ntprobnp", #"nt[- ]?pro[- ]?bnp"#), ("bnp", #"bnp"#), ("a1c", #"hba1c|hgba1c|a1c|h(?:a)?emoglobin a1c"#),
        ("hb", #"hgb|hbg|hb|h(?:a)?emoglobin"#), ("hct", #"hct|h(?:a)?ematocrit"#), ("wbc", #"wbc|wcc|white (?:blood )?(?:cell )?count"#),
        ("plt", #"platelet count|platelets?|plts?"#), ("inr", #"inr"#), ("fibrinogen", #"fibrinogen|fib|fbg"#),
        ("na", #"(?-i:Na)\+?|na(?=\s*[:=]?\s*1\d\d(?!\d))|sodium"#), ("k", #"(?-i:K)\+?|k(?=\s*[:=]?\s*[1-9]\.\d(?!\d))|potassium"#), ("cl", #"(?-i:Cl|CL)-?|cl(?=\s*[:=]?\s*(?:[789]\d|1[0-4]\d)(?!\d))|chloride"#),
        ("hco3", #"hco3-?|hco₃|bicarbonate|bicarb|tco2"#), ("bun", #"bun"#), ("cr", #"creatinine|creat|scr|cr"#), ("gfr", #"e?gfr"#),
        ("glucose", #"glucose|gluc|glu|fsbg|fsbs|bgl|bg|cbg|(?-i:BS)|poc glucose|blood (?:sugar|glucose)|sugar"#),
        ("albumin", #"albumin|alb"#), ("tbili", #"total bilirubin|bilirubin|t\.? ?bili|tbili|bili"#),
        ("ast", #"(?-i:AST)|sgot"#), ("alt", #"(?-i:ALT)|sgpt"#), ("alp", #"alkaline phosphatase|alk ?phos|alp"#), ("tsh", #"tsh"#),
        ("lactate", #"lactate|lactic acid|lac"#), ("ica", #"ionized ca(?:lcium)?|ionised ca(?:lcium)?|i-ca|ica"#), ("ph", #"(?-i:pH)|ph(?=\s*[:=]?\s*[67]\.\d)"#),
        ("paco2", #"paco2|pco2|paco₂|pco₂"#), ("pao2", #"pao2|po2|pao₂|po₂"#), ("be", #"(?-i:BE)|be(?=\s*[:=]?\s*[-−]\d)|base excess"#), ("bd", #"(?-i:BD)|base deficit"#),
        ("ptt", #"aptt|ptt"#), ("act", #"(?-i:ACT)|act(?=\s*[:=]?\s*[1-9]\d\d(?!\d))|activated clotting time"#), ("co2", #"co2|co₂"#),
    ]

    /// After the name: "of", ":" or "=", an inequality (left unread), the number, "k" written onto it (platelets) or
    /// "%" (HbA1c, hematocrit), and no dose unit after it ("K 20 mEq" is a dose).
    private static let labValue = #"\s*(?:of|is|was|:|=)?\s*([<>≤≥]\s*)?([-−]?\d{1,3}(?:,\d{3})+|[-−]?\d+(?:\.\d+)?)(?:(k)(?![A-Za-z0-9])|\s*(%))?(?![\d.]|\s*/\s*\d|\s*(?:mg|mcg|ug|units?|u|meq|g|gm|cm|mm|ml|cc|kg|lb|mins?|hrs?)\b(?!\s*/))"#

    private static let vitaminBefore = NoteRx(#"\bvit(?:amin)?\.?\s*$"#)
    /// "a fib", "in fib 130s", "AF": a rhythm, not a fibrinogen.
    private static let fibBefore = NoteRx(#"\b(?:a|af|in|atrial|v|vent|ventricular|rapid|new|fast|slow|paroxysmal|persistent|permanent|coarse|fine)[- ]?$"#)
    /// A dose given, not a lab value, said right next to the number: "bicarb 1 amp", "bicarb 50 given", "K 10 IV", "gave
    /// bicarb 50". "K 6.4 given insulin" is a potassium: "given" goes with the insulin.
    private static let doseAfter = NoteRx(#"^\s*(?:amps?\b|ampules?\b|ampoules?\b|vials?\b|iv\b|ivp\b|ivpb\b|im\b|po\b|sq\b|push(?:ed)?\b|meq\b(?!\s*/)|[x×]\s?\d|(?:given|gave)\b\s*(?:$|[,;.)]|iv\b|ivp\b|im\b|po\b|over\b|at\b|x\s?\d|now\b))"#)
    private static let doseBefore = NoteRx(#"\b(?:gave|give|giving|given|administered|push(?:ed)?|bolused|replete[ds]?\s+with)\s*$"#)
    /// After a trend's next number: a dose or blood, not the test's value ("Hb 6.9 then 2 PRBC", "K 6.4 then 1 amp").
    private static let trendStop = NoteRx(#"^\s*(?:[x×]\s?\d|runs?\b|amps?\b|ampules?\b|vials?\b|units?\b|u\b|mg\b|mcg\b|g\b|gm\b|meq\b|ml\b|cc\b|iv\b|im\b|po\b|bags?\b|doses?\b|tabs?\b|"# + product + #"(?![A-Za-z]))"#)
    /// The next value of a trend ("0.9 → 1.6", "11 -> 7.8", "0.9 to 1.6", "3.1 then 4.2").
    private static let trendAfter = NoteRx(#"^[\s,)\]]*(?:-+>|→|⟶|➝|=>|\bto\b|\bthen\b)\s*([-−]?\d+(?:\.\d+)?)(?!\d|\.\d|\s*/\s*\d|\s*(?:mg|mcg|ug|units?|u|meq|g|gm|ml|cc)\b(?!\s*/))"#)
    /// A value marked as earlier ("baseline Cr 1.1"); "now 1.6" after it is the current one. On the Intraoperative
    /// tab a preoperative value is earlier too.
    private static let earlierBefore = NoteRx(#"\b(?:baseline|prior|previous(?:ly)?|admission|admit|initial|outside|osh|historical|(?<!year )(?<!years )(?<!yr )(?<!-)old|yesterday(?:'s)?|last\s+(?:month|week|year|wk|mo|yr)(?:'s)?|(?:\d+|a|an|one|two|three|few|several)\s*(?:days?|d|wks?|weeks?|mos?|months?|yrs?|years?)\s+ago)[\s:()\[\]]*$"#)
    private static let preopBefore = NoteRx(#"\b(?:pre-?op(?:erative)?|preoperative)[\s:()\[\]]*$"#)
    /// "venous" or "central venous" on the line: gas values read by name are not arterial ("venous pH 7.28 pCO2 55").
    private static let venousWord = NoteRx(#"\b(?:vbg|venous|capillary)\b(?!\s*(?:catheter|cath|line|access|sheath|cannula|pressure|thrombo\w*|duplex|insufficiency|stasis))"#)
    private static let nowAfter = NoteRx(#"^[\s,;()\[\]]*(?:now|currently|current|today|repeat|latest|new)\b[\s:()\[\]]*([-−]?\d+(?:\.\d+)?)(?!\d|\.\d|\s*/\s*\d)"#)
    private static let hemolyzed = NoteRx(#"\bh(?:a)?emoly[sz](?:ed|is)\b"#)
    static let hemolyzedNote = "Hemolyzed: may be falsely high."

    /// Ionized calcium in mmol/L is about 0.3 to 2.5; 3 to 7 is likely mg/dL (4.6–5.3 mg/dL is normal), asked as the
    /// SpO₂ is ("iCa 3.9 · mg/dL = 0.97 mmol/L?") and filed in mmol/L only once chosen.
    static let icaQuestion = "quick:ica"
    static let icaAnswer = "ica-mgdl"

    private static func askICa(_ v: Double, _ c: QuickContext, _ out: inout QuickOut) {
        let mmol = (v / 4.008 * 100).rounded() / 100
        let reading = "mg/dL = " + NumText.short(mmol) + " mmol/L"
        let asked = PatientNote.question(icaQuestion, "iCa " + NumText.short(v), value: NumText.short(v),
                                         options: [AbbreviationMeaning(reading, id: icaAnswer)], usual: icaAnswer, c.choices)
        let answer = asked.answer
        if !out.questions.contains(where: { $0.id == icaQuestion }) { out.questions.append(asked.question) }
        if answer == icaAnswer { addLab("ica", mmol, c, &out, note: "Read as " + NumText.short(v) + " " + reading + ".") }
    }

    private static func readLabs(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        let text = s.text
        let ns = text as NSString
        var hits: [(key: String, m: NSTextCheckingResult)] = []
        for (key, rx) in labAliases {
            if key == "co2" && c.tab == .intraop { continue }
            for m in rx.all(text) { hits.append((key, m)) }
        }
        hits.sort { $0.m.range.location != $1.m.range.location ? $0.m.range.location < $1.m.range.location : $0.m.range.length > $1.m.range.length }
        var taken: [NSRange] = []
        var venousShown = false
        /// The value as filed: platelets and white cells in thousands, a base deficit as a negative base excess.
        func normal(_ key: String, _ v: Double) -> Double? {
            switch key {
            case "plt": return v >= 10_000 ? v / 1000 : v
            case "wbc": return v >= 1000 ? v / 1000 : v
            case "bd": return v >= 0 ? -v : nil
            default: return v
            }
        }
        for (key, m) in hits {
            guard !taken.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) else { continue }
            let before = ns.substring(to: m.range.location)
            let rest = ns.substring(from: m.range.location + m.range.length)
            if key == "k", vitaminBefore.first(before) != nil { continue }
            if key == "fibrinogen", fibBefore.first(before) != nil || rest.hasPrefix("s") { continue }
            if key == "glucose", !c.means("bs-sugar", at: m.range) { continue }
            guard group(m, 1, text) == nil, let first = number(m, 2, text) else { continue }
            if group(m, 3, text) != nil && key != "plt" && key != "wbc" { continue }
            if group(m, 4, text) != nil && key != "a1c" && key != "hct" { continue }
            guard var v = normal(key, first) else { continue }
            let k = key == "bd" ? "be" : (key == "co2" ? "hco3" : key)
            var r = m.range
            let p = around(m.range, in: text)
            func leave(_ why: String) {
                taken.append(r)
                s.mask(r)
                out.skip((s.original as NSString).substring(with: m.range).trimmingCharacters(in: .whitespaces) + " · " + why)
            }
            // A dose given is not a lab value.
            if doseAfter.first(rest) != nil || doseBefore.first(before) != nil {
                leave("a dose, not a lab value")
                continue
            }
            // A venous gas's values are not arterial ones.
            if ["ph", "paco2", "pao2"].contains(k), venousGas.first(text) != nil || venousWord.first(text) != nil {
                taken.append(r)
                s.mask(r)
                if !venousShown { out.skip("Venous gas · not an arterial gas, not added") }
                venousShown = true
                continue
            }
            // A goal or a threshold ("goal Hb 8 to 10") is no value.
            if PatientNote.labGoal.first(before) != nil {
                leave("a goal, not a value")
                continue
            }
            func cut(_ t: String, _ n: Int) -> String { (t as NSString).substring(from: n) }
            // The values written for the test: the first, with its marks before it ("baseline Cr", "now Hb"), then each
            // after it ("now 1.6" is current; after an arrow, "to" or "then", current only as the last word), and the
            // marks after each, in brackets or not ("Cr 1.1 (baseline)", "K 3.1 on admit", "Cr 1.6 now"). A
            // preoperative value is an earlier one on the Intraoperative tab only.
            let preopEarlier = c.tab == .intraop
            var values: [(v: Double, current: Bool, earlier: Bool)] = [
                (v, PatientNote.labCurrentBefore.first(before) != nil,
                 earlierBefore.first(before) != nil || (preopEarlier && preopBefore.first(before) != nil)),
            ]
            var later = rest
            while true {
                let last = values.count - 1
                if let e = PatientNote.labEarlierAfter.first(later) {
                    let word = (later as NSString).substring(with: e.range).lowercased()
                    if preopEarlier || !(word.contains("preop") || word.contains("pre-op")) { values[last].earlier = true }
                    r.length += e.range.length
                    later = cut(later, e.range.length)
                }
                if let n = PatientNote.labCurrentAfter.first(later) {
                    values[last].current = true
                    r.length += n.range.length
                    later = cut(later, n.range.length)
                }
                if let t = nowAfter.first(later), let next = number(t, 1, later).flatMap({ normal(key, $0) }) {
                    values.append((next, true, false))
                    r.length += t.range.length
                    later = cut(later, t.range.length)
                } else if let t = trendAfter.first(later), let next = number(t, 1, later).flatMap({ normal(key, $0) }),
                          trendStop.first(cut(later, t.range.location + t.range.length)) == nil {
                    values.append((next, PatientNote.labEnd.first(cut(later, t.range.location + t.range.length)) != nil, false))
                    r.length += t.range.length
                    later = cut(later, t.range.length)
                } else {
                    break
                }
            }
            // One value: filed unless marked earlier. Two or more: the one marked current, if exactly one is; otherwise
            // asked ("Cr: 1.1 or 1.6?"), and nothing filed until chosen.
            var distinct: [Double] = []
            for x in values where !distinct.contains(x.v) { distinct.append(x.v) }
            var current: [Double] = []
            for x in values where x.current && !x.earlier && !current.contains(x.v) { current.append(x.v) }
            let rk = c.tab == .intraop && k == "hco3" ? "hco3a" : k
            if values.allSatisfy({ $0.earlier }) {
                leave(distinct.count == 1 ? "an earlier value, not added" : "earlier values, not added")
                continue
            } else if distinct.count == 1 {
                v = distinct[0]
            } else if current.count == 1 {
                v = current[0]
            } else {
                taken.append(r)
                s.mask(r)
                let plausible = distinct.filter { PatientLabs.isPlausible(rk, $0) }
                if plausible.count > 1 {
                    askLab(rk, plausible, c, &out)
                } else if let only = plausible.first {
                    addLab(k, only, c, &out)
                } else {
                    out.skip((s.original as NSString).substring(with: r).trimmingCharacters(in: .whitespaces) + " · not a plausible value, not added")
                }
                continue
            }
            var note: String?
            if values.count > 1, v != values[0].v { note = "Was " + NumText.short(values[0].v) + (values[0].earlier ? " earlier" : "") + ": the current value is added." }
            if k == "k", hemolyzed.first(p.before + " " + p.after) != nil { note = hemolyzedNote }
            // Ionized calcium: mmol/L, or mg/dL once chosen, or nothing.
            if k == "ica", c.tab == .intraop || preopLabKeys.contains("ica"), !(0.3...2.5).contains(v) {
                taken.append(r)
                s.mask(r)
                if (3...7).contains(v) {
                    askICa(v, c, &out)
                } else {
                    out.skip("iCa " + NumText.short(v) + " · neither mmol/L nor mg/dL, not added")
                }
                continue
            }
            guard PatientLabs.isPlausible(rk, v) else {
                if r.length > m.range.length { leave("not a plausible value, not added") }
                continue
            }
            taken.append(r)
            s.mask(r)
            addLab(k, v, c, &out, note: note)
        }
    }

    // MARK: Panels and the blood gas

    /// The BMP fishbone in its order, Na K Cl HCO₃ BUN Cr glucose: "138/4.1/102/24/18/1.1/162" or "138|4.1|102|24|18|1.1<162".
    static let bmpRx = NoteRx(#"(?<![\d./|<>])(\d{2,3})\s*[/|]\s*(\d{1,2}(?:\.\d{1,2})?)\s*[/|]\s*(\d{2,3})\s*[/|]\s*(\d{1,2}(?:\.\d)?)\s*[/|]\s*(\d{1,3})\s*[/|]\s*(\d{1,2}(?:\.\d{1,2})?)\s*[/|<]\s*(\d{2,4})(?![\d./|<>])"#)
    private static let bmpKeys = ["na", "k", "cl", "hco3", "bun", "cr", "glucose"]

    private static func readFishbone(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        for m in bmpRx.all(s.text) {
            let vs = (1...7).compactMap { number(m, $0, s.text) }
            guard vs.count == 7, zip(bmpKeys, vs).allSatisfy({ PatientLabs.isPlausible($0.0, $0.1) }) else { continue }
            // Sodium above chloride and an anion gap that can be real: the values are in the panel's order.
            let gap = vs[0] - vs[2] - vs[3]
            guard vs[0] > vs[2], (-2...45).contains(gap) else { continue }
            s.mask(m.range)
            for (k, v) in zip(bmpKeys, vs) { addLab(k, v, c, &out) }
        }
    }

    /// The CBC fishbone: WBC > Hb / Hct < Plt.
    static let cbcRx = NoteRx(#"(?<![\d.>])(\d{1,3}(?:\.\d{1,2})?)\s*>\s*(\d{1,2}(?:\.\d)?)\s*/\s*(\d{1,2}(?:\.\d)?)\s*<\s*(\d{1,4})(?![\d.<])"#)
    private static let cbcKeys = ["wbc", "hb", "hct", "plt"]

    private static func readCBC(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        for m in cbcRx.all(s.text) {
            let vs = (1...4).compactMap { number(m, $0, s.text) }
            guard vs.count == 4, zip(cbcKeys, vs).allSatisfy({ PatientLabs.isPlausible($0.0, $0.1) }) else { continue }
            // The hematocrit runs about three times the hemoglobin: the two are in their places.
            guard vs[1] > 0, (2.0...4.5).contains(vs[2] / vs[1]) else { continue }
            s.mask(m.range)
            for (k, v) in zip(cbcKeys, vs) { addLab(k, v, c, &out) }
        }
    }

    /// pH / PaCO₂ / PaO₂, then optionally / HCO₃ / BE: "7.29/41/168/19/-6".
    static let gasRx = NoteRx(#"(?<![\d./|<>])([67]\.\d{1,2})\s*/\s*(\d{1,3}(?:\.\d)?)\s*/\s*(\d{1,3}(?:\.\d)?)(?:\s*/\s*(\d{1,2}(?:\.\d)?)(?:\s*/\s*([-−–+]?\s?\d{1,2}(?:\.\d)?))?)?(?![\d./|<>])"#)
    static let gasWord = NoteRx(#"\b(?:abg|arterial (?:blood )?gas|blood gas|gas)\b"#)
    static let venousGas = NoteRx(#"\b(?:vbg|venous (?:blood )?gas|capillary (?:blood )?gas|mixed venous)\b"#)
    private static let gasLabel = NoteRx(#"(?:\babg|\barterial (?:blood )?gas|\bblood gas|\bgas)\s*[:\-]?\s*$"#)
    /// A slashed count panel ("CBC 7.4/11/180") is not a gas.
    private static let cbcLabel = NoteRx(#"\b(?:cbc|h/h|h&h|hgb/hct|hbg/hct|hb/hct|wbc)\b"#)
    /// Between two gases in a trend ("7.21/55/68 → 7.32/42/180"): the later one is the current one.
    private static let gasTrend = NoteRx(#"^\s*,?\s*(?:-+>|→|⟶|➝|=>|\bto\b|\bthen\b|\bnow\b|\brepeat(?:ed)?\b)\s*:?\s*(?:(?:abg|gas)\s*:?\s*)?$"#)

    private static func readGas(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        // On the Intraoperative tab, or wherever "ABG" or "gas" is written; never a venous gas (its PO₂ is not a PaO₂).
        guard c.tab == .intraop || gasWord.first(s.text) != nil else { return }
        if venousGas.first(s.text) != nil || venousWord.first(s.text) != nil {
            // "venous 7.28/55/40", "central venous 7.30/50/38": left out, so no part of it is read as anything else.
            for m in gasRx.all(s.text) {
                s.mask(m.range)
                out.skip("Venous gas · not an arterial gas, not added")
            }
            return
        }
        let text = s.text
        let ns = text as NSString
        let all = gasRx.all(text)
        guard let firstGas = all.first, cbcLabel.first(around(firstGas.range, in: text).before) == nil else { return }
        // A trend: the last gas of the chain.
        var last = 0
        while last + 1 < all.count {
            let end = all[last].range.location + all[last].range.length
            guard gasTrend.first(ns.substring(with: NSRange(location: end, length: all[last + 1].range.location - end))) != nil else { break }
            last += 1
        }
        let m = all[last]
        guard let ph = number(m, 1, text), let co2 = number(m, 2, text), let o2 = number(m, 3, text),
              PatientLabs.isPlausible("ph", ph), PatientLabs.isPlausible("paco2", co2), PatientLabs.isPlausible("pao2", o2) else { return }
        // A PaCO₂ that low at a pH near normal is no gas.
        guard co2 >= 15 || ph < 7.3 else { return }
        let hco3 = number(m, 4, text)
        let be = number(m, 5, text)
        // Henderson–Hasselbalch: the bicarbonate the pH and PaCO₂ imply. A gas out of order (PaO₂ where the PaCO₂ goes)
        // implies an impossible one, and a bicarbonate or base excess given must agree with it.
        let implied = 0.0307 * co2 * pow(10, ph - 6.1)
        guard (3...60).contains(implied) else { return }
        if let h = hco3, !(PatientLabs.isPlausible("hco3a", h) && Swift.abs(h - implied) <= Swift.max(4, implied * 0.2)) { return }
        if let b = be {
            let expected = 0.93 * ((hco3 ?? implied) - 24.4 + 14.8 * (ph - 7.4))
            guard PatientLabs.isPlausible("be", b), Swift.abs(b - expected) <= 5 else { return }
        }
        var r = NSRange(location: firstGas.range.location, length: m.range.location + m.range.length - firstGas.range.location)
        if let label = gasLabel.first((text as NSString).substring(to: r.location)) {
            r = NSRange(location: label.range.location, length: r.location + r.length - label.range.location)
        }
        s.mask(r)
        let earlier = last > 0 ? "Earlier gas " + ns.substring(with: firstGas.range) + " left out: the last is added." : nil
        guard c.tab == .intraop else {
            return out.skip("Blood gas " + (text as NSString).substring(with: m.range) + " · on the Intraop tab")
        }
        var values: [(String, Double)] = [("ph", ph), ("paco2", co2), ("pao2", o2)]
        if let h = hco3 { values.append(("hco3a", h)) }
        if let b = be { values.append(("be", b)) }
        for (i, kv) in values.enumerated() { addLab(kv.0, kv.1, c, &out, note: i == 0 ? earlier : nil) }
    }

    // MARK: Vital signs

    /// A blood pressure: "BP 148/86", or a bare pair that a heart rate must follow to count.
    static let bpRx = NoteRx(#"(?<![\d./|<>:])(?:\b(bp|nibp|abp|art|blood pressure)\s*:?\s*)?(\d{2,3})\s*/\s*(\d{2,3})(?![\d./|<>%:])"#)
    /// Other pressures written as a pair (PA, RV, ventilator) are not the blood pressure.
    private static let notBPBefore = NoteRx(#"\b(?:pa|pap|pas|rv|lv|cvp|pcwp|wedge|mpap|swan|peep|ps|pip|vt|tv|bipap|cpap|niv|fio2|aug|augmentation)(?:\s+(?:pressures?|press|systolic|sys))?\s*(?:of|is|was|:|=)?\s*$"#)
    private static let vSep = #"^[\s,;|]*"#
    // 1.12: an "m" after the number is the patient's sex ("BP 120/70, 55m for TKA"), as an "f" already was: not a bare heart rate.
    private static let noUnit = #"(?![\d.%/])(?!\s*(?:g|ga|gauge|fr|f|m|mg|mcg|kg|cm|mm|ml|l|lpm|units?|u|mmhg)\b)"#
    private static let vHR = NoteRx(vSep + #"(?:hr|heart rate|pulse|p)\s*:?\s*(\d{2,3})"# + noUnit + #"(?:\s*(?:bpm|/min)\b)?"#)
    private static let vSpO2 = NoteRx(vSep + #"(?:spo2|spo₂|sats?|o2 sat|sao2|pulse ox)\s*:?\s*(\d{2,3})(?![\d.])\s*%?"#)
    private static let vPercent = NoteRx(vSep + #"(\d{2,3})\s*%"#)
    private static let vRoomAir = NoteRx(vSep + #"(?:on\s+)?(ra|room air)\b"#)
    private static let vOxygen = NoteRx(vSep + #"(?:on\s+)?(?:\d{1,2}(?:\.\d)?\s*(?:l|lpm|l/min|liters?)\b(?:\s*(?:nc|o2|oxygen))?|nc\b|nasal cannula|fm\b|face ?mask|nrb\b|non-?rebreather|hfnc\b|high[- ]flow|bipap\b|cpap\b|niv\b|o2\b|oxygen)"#)
    private static let vRR = NoteRx(vSep + #"(?:rr|resps|respirations|resp(?:iratory)? rate|resp|r)\s*:?\s*(\d{1,2})"# + noUnit + #"(?:\s*/min\b)?"#)
    private static let vTemp = NoteRx(vSep + #"(?:temperature|tmax|temp|t)\s*:?\s*(\d{2,3}(?:\.\d{1,2})?)\s*(?:°\s*)?([cf])?(?![\d%/.A-Za-z])"#)
    private static let vBareTemp = NoteRx(vSep + #"(\d{2,3}\.\d)\s*(?:°\s*)?([cf])?(?![\d%/.A-Za-z])"#)
    private static let vBare = NoteRx(vSep + #"(\d{1,3})"# + noUnit + #"(?:\s*(?:bpm|/min)\b)?"#)

    private static func readVitals(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        let text = s.text
        let ns = text as NSString
        guard let m = bpRx.all(text).first(where: { m in
            m.range(at: 1).location != NSNotFound || notBPBefore.first(ns.substring(to: m.range.location)) == nil
        }), let sbp = number(m, 2, text), let dbp = number(m, 3, text) else { return }
        let labeled = m.range(at: 1).location != NSNotFound
        guard (50...260).contains(sbp), (20...160).contains(dbp), sbp > dbp else { return }

        var taken: [NSRange] = [m.range]
        var hr: Double?, rr: Double?, spo2: Double?, temp: Double?
        var fahrenheit: Double?
        var roomAir = false, onOxygen = false, afterSpO2 = false
        var at = m.range.location + m.range.length
        var first = true
        while at < ns.length {
            let rest = ns.substring(from: at)
            func step(_ t: NSTextCheckingResult, take: Bool = true) {
                if take { taken.append(shifted(t.range, at)) }
                at += t.range.length
            }
            var matched = true
            if hr == nil, let t = vHR.first(rest) {
                guard let v = number(t, 1, rest), (20...220).contains(v) else { break }
                hr = v
                step(t)
                afterSpO2 = false
            } else if spo2 == nil, let t = vSpO2.first(rest) ?? vPercent.first(rest) {
                guard let v = number(t, 1, rest), (50...100).contains(v) else { break }
                spo2 = v
                step(t)
                afterSpO2 = true
            } else if afterSpO2, let t = vRoomAir.first(rest),
                      c.means("ra-air", at: shifted(t.range(at: 1), at)) {
                roomAir = true
                step(t)
                afterSpO2 = false
            } else if afterSpO2, let t = vOxygen.first(rest) {
                // The oxygen is left for the note reader; the saturation on it is not SpO₂ on room air.
                onOxygen = true
                step(t, take: false)
                afterSpO2 = false
            } else if rr == nil, let t = vRR.first(rest) {
                guard let v = number(t, 1, rest), (4...60).contains(v) else { break }
                rr = v
                step(t)
                afterSpO2 = false
            } else if temp == nil, let t = vTemp.first(rest) ?? vBareTemp.first(rest) {
                guard var v = number(t, 1, rest) else { break }
                let unit = group(t, 2, rest)?.lowercased()
                let bare = vTemp.first(rest) == nil
                if unit == "f" || (unit == nil && (bare ? (93...108).contains(v) : (86...110).contains(v))) {
                    fahrenheit = v
                    v = ((v - 32) * 5 / 9 * 10).rounded() / 10
                } else if unit == nil && bare && !(34...42.5).contains(v) {
                    break
                }
                guard (30...43).contains(v) else { break }
                temp = v
                step(t)
                afterSpO2 = false
            } else if let t = vBare.first(rest), let v = number(t, 1, rest) {
                if hr == nil, (20...220).contains(v) {
                    hr = v
                } else if hr != nil, rr == nil, (4...60).contains(v) {
                    rr = v
                } else {
                    break
                }
                step(t)
                afterSpO2 = false
            } else {
                matched = false
            }
            if !matched { break }
            // A bare pair is a blood pressure only with a heart rate right after it.
            if first && !labeled && hr == nil { return }
            first = false
        }
        guard labeled || hr != nil else { return }
        for r in taken { s.mask(r) }
        guard c.tab == .preop else { return out.skip(vitalsElsewhere) }
        func finding(_ key: String, _ v: Double, note: String? = nil) -> PatientNoteFinding? {
            guard let f = PatientCatalog.vitals.first(where: { $0.id == key }) else { return nil }
            let unit = f.unit.hasPrefix("/") || f.unit == "%" ? f.unit : " " + f.unit
            return PatientNoteFinding(id: "vital:" + key, section: PatientNote.Part.vitals, label: f.label + " " + NumText.short(v) + unit,
                                      change: .vital(key, v), note: note)
        }
        func add(_ key: String, _ v: Double, note: String? = nil) {
            if let f = finding(key, v, note: note) { out.add(f) }
        }
        add("sbp", sbp)
        add("dbp", dbp)
        if let v = hr { add("hr", v) }
        if let v = spo2 {
            if onOxygen {
                out.skip(oxygenNotice(v))
            } else if let f = finding("spo2", v) {
                addSpO2(f, v, roomAir: roomAir || roomAirStated(s.original, c), c, &out)
            }
        }
        if let v = rr { add("rr", v) }
        if let v = temp { add("temp", v, note: fahrenheit.map { "Read as " + NumText.short($0) + " °F." }) }
    }

    // MARK: Blood products

    private static let product = #"(prbcs?|rbcs?|red (?:blood )?cells?|packed (?:red )?cells|ffp|plasma|plts?|platelets?|cryo(?:precipitate)?|whole blood|ltowb)"#
    /// "2 PRBC", "+2 FFP", "2u PRBC", "1 pool cryo", "1 apheresis plt".
    static let bloodBefore = NoteRx(#"(?<![\w.+×])([+x×]\s*)?(\d{1,3})\s*(?:(?:u|units?)\s+)?(?:(pools?|apheresis|bags?|doses?)\s+)?(?:(?:units?|bags?)\s+)?(?:of\s+)?"# + product + #"(?![A-Za-z])"#)
    /// "PRBC x2", "cryo 10", "plt 1", "FFP 2u".
    static let bloodAfter = NoteRx(#"(?<![A-Za-z])"# + product + #"\s*(?:[x×+:]\s*)?(\d{1,3})(?:\s*(u|units?|pools?|doses?|bags?)\b)?(?![\d.]|(?:st|nd|rd|th)\b|\s*(?:k\b|%|ml|mg|mcg))"#)
    static let cellSaverAfter = NoteRx(#"(?<![A-Za-z])(?:cell\s*-?\s*sav(?:er|ed)|cellsaver|cell\s*salvage|salvaged blood)(?:\s+(?:returned|given|back))?\s*:?\s*\+?\s*(\d{2,4})\s*(?:ml|cc)?(?![\d.])"#)
    static let cellSaverBefore = NoteRx(#"(?<![\w.])(\d{2,4})\s*(?:ml|cc)\s+(?:of\s+)?(?:cell\s*-?\s*sav(?:er|ed)|cellsaver|cell\s*salvage|salvaged blood)"#)
    /// Blood that is ordered or waiting, not given.
    private static let notGiven = NoteRx(#"\b(?:available|in (?:the )?room|cross-?matched|crossmatch|x-?matched|type and cross|t&c|ready|on hold|ordered|requested|consented|if needed|if|prn|standby|(?<!as )plan(?:ned|ning)?|pending|will (?:give|transfuse|hang|need|get|start)|to (?:give|transfuse|hang)|consider(?:ing)?|may need|might need|anticipated?)\b"#)

    private static func productKey(_ word: String) -> String {
        let w = word.lowercased()
        if w.hasPrefix("ffp") || w.hasPrefix("plasma") { return "plasma" }
        if w.hasPrefix("pl") { return "platelets" }
        if w.hasPrefix("cryo") { return "cryo" }
        if w.hasPrefix("whole") || w == "ltowb" { return "wholeBlood" }
        return "prbc"
    }

    static let poolNote = "A pool read as 5 units, as the Fluids +5 button counts it; change it there if your pools differ."

    /// Each mention is its own finding ("cryo 10, 1 pool cryo": Cryo +10 and Cryo +5 (1 pool)), so either can be left
    /// out; the chips put the running total on the last one.
    /// "PRBC 3rd unit", "3rd unit of PRBC": one more unit, not three.
    static let ordinalAfter = NoteRx(#"(?<![A-Za-z])"# + product + #"\s*(?:#\s*)?(\d{1,2})(?:st|nd|rd|th)\b(?:\s+(unit|bag|pool)s?\b)?"#)
    static let ordinalBefore = NoteRx(#"(?<![\w.])(\d{1,2})(?:st|nd|rd|th)\s+(?:(unit|bag|pool)s?\s+(?:of\s+)?)?"# + product + #"(?![A-Za-z])"#)
    /// "unit 3 of PRBC": the third unit, one more.
    static let unitNumber = NoteRx(#"(?<![A-Za-z])(unit|bag)\s*#?\s*(\d{1,2})\s+(?:of\s+)?"# + product + #"(?![A-Za-z])"#)
    /// A product named anywhere, for the words around it to go with the nearest one.
    static let productWord = NoteRx(#"(?<![A-Za-z])"# + product + #"(?![A-Za-z])"#)
    /// Between a product and a word about it, only a count ("2 PRBC available", "PRBC x2 declined").
    private static let countWord = NoteRx(#"^(?:[+x×]?\d+(?:\.\d+)?(?:u|units?)?|x|×|u|units?|bags?|pools?|of|the|apheresis|doses?|were|was|is|are|been|now|just|already|all|[()#:,.-])$"#)
    /// Not given, said after the product: "2 PRBC not given", "2 FFP held", "PRBC x2 declined".
    private static let notGivenAfter = NoteRx(#"\b(?:not\s+(?:given|transfused|hung|started|needed|used)|never\s+(?:given|transfused|hung|used)|returned\s+to\s+(?:the\s+)?(?:(?:blood\s+)?bank|(?-i:BB))|sent\s+back|unused|held|holding|on hold|declined|refused|cancell?ed|wasted|deferred|discontinued|stopped)\b"#)
    /// Said to be given, next to the product ("2 PRBC given", "gave 2 FFP", "PRBC 3 of 4 hanging"); not "to be given".
    private static let givenWord = NoteRx(#"(?<!\bbe )(?<!\bto )\b(?:given|gave|transfused|transfusing|hung|hanging|running|infusing|infused|administered)\b"#)
    /// Blood that may not have been given yet, anywhere in the clause: the product is asked about unless said given.
    private static let unsureCue = NoteRx(#"\b(?:available|in (?:the )?room|in the or|in (?-i:OR)|cross-?matched|crossmatch|x-?matched|type and (?:cross|screen)|t&c|ready|on hold|ordered|requested|consented|if|prn|standby|(?<!as )plan(?:ned|ning|s)?|pending|will|to (?:give|transfuse|hang)|consider(?:ing)?|may need|might need|anticipated?|returned to|sent back|send back|blood bank|(?-i:BB)|cooler|on the way|coming)\b"#)
    /// Where a clause ends: a full stop, a semicolon or a new line.
    private static let clauseEnd = NoteRx(#"[;\n]|\.(?=\s|$)"#)
    /// "PRBC 3 of 4": the third unit of four, one more. "3 of 4 PRBC" could be that or three of the four: not read.
    static let ofAfter = NoteRx(#"(?<![A-Za-z])"# + product + #"\s*(?:#\s*)?(\d{1,2})(?:\s+of\s+|\s*/\s*)(\d{1,2})(?![\d./])"#)
    static let ofBefore = NoteRx(#"(?<![\w.+×/])(\d{1,2})(?:\s+of\s+(?:the\s+)?|\s*/\s*)(\d{1,2})\s+(?:(?:units?|bags?)\s+(?:of\s+)?)?"# + product + #"(?![A-Za-z])"#)
    /// Blood files without a question only when the rest of its part of the piece (split at "and", "&", "plus") is
    /// counts, products, units, "given" wording or a connector; any other word asks "given?". The words and phrases
    /// allowed, and how the rest is cut into words.
    private static let bloodJoin = NoteRx(#"\band\b|&|\bplus\b"#)
    private static let bloodHarmlessPhrase = NoteRx(#"\b(?:so far|to date|in total)\b"#)
    private static let asPlanned = NoteRx(#"\bas planned\b"#)
    private static let bloodToken = NoteRx(#"[A-Za-z]+|\d+(?:\.\d+)?[A-Za-z]*|\?"#)
    private static let bloodWords: Set<String> = [
        "u", "unit", "units", "bag", "bags", "pool", "pools", "dose", "doses", "apheresis", "of", "the", "x", "total", "cumulative",
        "ml", "cc", "given", "gave", "transfused", "transfusing", "hung", "hanging", "running", "infused", "infusing",
        "administered", "and", "also", "then", "now", "more", "another", "additional", "were", "was", "been", "all",
        "prbc", "prbcs", "rbc", "rbcs", "red", "blood", "cells", "cell", "packed", "ffp", "plasma", "plt", "plts", "platelet",
        "platelets", "cryo", "cryoprecipitate", "whole", "ltowb", "saver", "cellsaver",
    ]
    private static let bloodNumberSuffixes: Set<String> = ["", "u", "unit", "units", "st", "nd", "rd", "th", "ml", "cc"]
    private static let unitWordBefore = NoteRx(#"\b(?:unit|bag)\s*#?\s*$"#)
    static let bloodQuestion = "quick:blood:"
    static let bloodGiven = "blood-given"
    static let bloodNotYet = "blood-not-given"

    private static func clauseRange(_ r: NSRange, in text: String) -> NSRange {
        var lo = 0
        var hi = (text as NSString).length
        for m in clauseEnd.all(text) {
            if m.range.location + m.range.length <= r.location {
                lo = Swift.max(lo, m.range.location + m.range.length)
            } else if m.range.location >= r.location + r.length {
                hi = Swift.min(hi, m.range.location)
                break
            }
        }
        return NSRange(location: lo, length: Swift.max(0, hi - lo))
    }

    /// Given before the case or somewhere else: not this case's.
    private static let beforeCase = NoteRx(#"\b(?:yesterday|overnight|last night|pre-?op(?:eratively)?|preoperative(?:ly)?|before (?:the )?(?:case|surgery|or|induction)|prior to (?:the )?(?:case|surgery|arrival|induction)|in (?:the )?(?:icu|ed|er|pacu|floor|ward|cath lab)|icu|osh|outside hospital|on the floor|days? ago)\b"#)
    /// A running total restated ("4 PRBC total"): the total, not more. A count is the total only with "total" right next
    /// to it; "2 PRBC (total 4)" is 2 more, with the total written beside it.
    private static let totalWord = NoteRx(#"\b(?:total|in total|cumulative|so far|to date)\b"#)
    private static let totalBefore = NoteRx(#"\b(?:total(?:\s+of)?|in total|cumulative)\s*:?\s*$"#)
    private static let totalAfter = NoteRx(#"^\s*(?:total|in total|so far|to date|cumulative)\b(?!\s*:?\s*\(?\d)"#)
    private static let statedTotal = NoteRx(#"\(?\s*(?:\btotal(?:\s+of)?\s*:?\s*(\d{1,3})|(\d{1,3})\s*(?:units?\s+)?total\b)\s*\)?"#)
    static let cellSaverWord = NoteRx(#"\b(?:cell\s*-?\s*sav(?:er|ed)|cellsaver|cell\s*salvage|salvaged blood)\b"#)
    /// The cell saver volume given back ("350 mL returned"), which is what is filed.
    static let cellSaverReturned = NoteRx(#"(?<![\d.])(\d{2,4})\s*(?:ml|cc)?\s*(?:returned|reinfused|re-infused|given back|back to (?:the )?patient)\b"#)
    /// The volume processed or collected, not given back.
    private static let processedAfter = NoteRx(#"^\s*(?:ml|cc)?\s*(?:processed|collected|suctioned|salvaged|spun|washed|in (?:the )?reservoir)\b"#)

    /// Each mention is its own finding ("cryo 10, 1 pool cryo": Cryo +10 and Cryo +5 (1 pool)), so either can be left
    /// out; the chips put the running total on the last one. Each count belongs to its product: a piece written product
    /// first ("PRBC 3 FFP 2") gives the number after a product to it, one written count first ("2 PRBC 3 FFP") the number
    /// before.
    private static func readBlood(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        /// The line as blood reading starts: what earlier readers took (a gas, vital signs) is already blanked.
        let typed = s.text
        var mentions: [(key: String, n: Double, pools: Double, at: Int, total: Bool, ordinal: String?, stated: Double?, ask: Bool, typed: String, plus: Bool)] = []
        /// The words of a kind ("ready", "not given", "yesterday") that go with the product at the range: those whose
        /// nearest product it is, with nothing but a count between ("2 PRBC given and 2 FFP ready": only the FFP is
        /// ready; "2 PRBC 2 FFP repeat TEG pending": the TEG is pending).
        func about(_ rx: NoteRx, _ r: NSRange, _ text: String) -> [NSRange] {
            let ns = text as NSString
            let piece = pieceRange(r, in: text)
            let pieceText = ns.substring(with: piece)
            let products = productWord.all(pieceText).map { shifted($0.range, piece.location) }
            func gap(_ p: NSRange, _ g: NSRange) -> Int {
                g.location >= p.location + p.length ? g.location - (p.location + p.length) : Swift.max(0, p.location - (g.location + g.length))
            }
            var found: [NSRange] = []
            for m in rx.all(pieceText) {
                let g = shifted(m.range, piece.location)
                guard let nearest = products.min(by: { gap($0, g) < gap($1, g) }), NSIntersectionRange(nearest, r).length > 0 else { continue }
                let lo = Swift.min(nearest.location + nearest.length, g.location + g.length)
                let hi = Swift.max(nearest.location, g.location)
                let between = hi > lo ? ns.substring(with: NSRange(location: lo, length: hi - lo)) : ""
                let real = between.split(whereSeparator: { $0.isWhitespace }).filter { countWord.first(String($0)) == nil }
                if real.isEmpty { found.append(g) }
            }
            return found
        }
        /// The words in the product's clause that it may not be given yet: in its piece, in a piece before it ("plan: 2
        /// PRBC, 2 FFP", "if Hb < 7, give 2 PRBC"), or ending the list of blood it is in ("2 PRBC, 2 FFP ready"). Looked
        /// for as typed, so a word masked for one product still counts for the next.
        func unsureCues(_ r: NSRange) -> [NSRange] {
            let ns = s.original as NSString
            let clause = clauseRange(r, in: s.original)
            var pieces: [NSRange] = []
            var start = clause.location
            let end = clause.location + clause.length
            for i in clause.location..<end where ns.character(at: i) == 44 {
                pieces.append(NSRange(location: start, length: i - start))
                start = i + 1
            }
            pieces.append(NSRange(location: start, length: end - start))
            guard let at = pieces.firstIndex(where: { NSLocationInRange(r.location, $0) }) else { return [] }
            func cues(_ p: NSRange) -> [NSRange] { unsureCue.all(ns.substring(with: p)).map { shifted($0.range, p.location) } }
            var found = pieces[..<at].flatMap { cues($0) } + cues(pieces[at])
            for p in pieces[(at + 1)...] {
                let c = cues(p)
                found += c
                if !c.isEmpty || productWord.first(ns.substring(with: p)) == nil { break }
            }
            return found
        }
        /// The product's part of its piece: the piece, within its sentence, cut at "and", "&" or "plus" ("2 PRBC given
        /// and 2 FFP ready").
        func segment(_ r: NSRange) -> NSRange {
            let piece = NSIntersectionRange(pieceRange(r, in: typed), clauseRange(r, in: typed))
            var lo = piece.location
            var hi = piece.location + piece.length
            for m in bloodJoin.all((typed as NSString).substring(with: piece)) {
                let at = shifted(m.range, piece.location)
                if at.location + at.length <= r.location {
                    lo = Swift.max(lo, at.location + at.length)
                } else if at.location >= r.location + r.length {
                    hi = Swift.min(hi, at.location)
                    break
                }
            }
            return NSRange(location: lo, length: Swift.max(0, hi - lo))
        }
        /// The words in its part besides counts, products, units, "given" wording and connectors ("to be given",
        /// "thawing", "in OR", "for Hb 6.8"): any one of them makes the product a question.
        func otherWords(_ r: NSRange, _ seg: NSRange) -> [String] {
            let blanked = (typed as NSString).replacingCharacters(in: r, with: String(repeating: " ", count: r.length)) as NSString
            var rest = blanked.substring(with: seg)
            let said = givenWord.first(rest) != nil
            let phrases = said ? [bloodHarmlessPhrase, asPlanned] : [bloodHarmlessPhrase]
            for rx in phrases {
                rest = rx.re?.stringByReplacingMatches(in: rest, options: [], range: NSRange(location: 0, length: (rest as NSString).length), withTemplate: " ") ?? rest
            }
            return bloodToken.all(rest).compactMap { m -> String? in
                let w = (rest as NSString).substring(with: m.range).lowercased()
                if let first = w.unicodeScalars.first, CharacterSet.decimalDigits.contains(first) {
                    let suffix = String(w.drop { $0.isNumber || $0 == "." })
                    return bloodNumberSuffixes.contains(suffix) ? nil : w
                }
                return bloodWords.contains(w) ? nil : w
            }
        }
        /// Whether the product at the range was given in this case. Said not given, or given before the case: masked and
        /// shown. Any word in its part of the piece that is not a count, a unit, "given" wording or a connector: asked,
        /// and filed only once answered given. Otherwise, said given: given; a word earlier in the clause or ending its
        /// list that it may not be given yet ("plan:", "if", "ready"): asked. The cell saver is never asked.
        enum Status { case given, notGiven, ask }
        func status(_ r: NSRange, _ text: String, asks: Bool = true) -> Status {
            let p = around(r, in: text)
            if pieceNegation.first(p.before) != nil { return .notGiven }
            /// Leaves the product out, masking it and the words of that kind in its piece (shown, not left as unread text).
            func leave(_ rx: NoteRx, _ why: String) -> Status {
                s.mask(r)
                let piece = pieceRange(r, in: text)
                for m in rx.all((text as NSString).substring(with: piece)) { s.mask(shifted(m.range, piece.location)) }
                out.skip(why)
                return .notGiven
            }
            if about(notGivenAfter, r, text).contains(where: { $0.location >= r.location + r.length }) {
                return leave(notGivenAfter, "Blood products not given · not added")
            }
            if !about(beforeCase, r, text).isEmpty { return leave(beforeCase, "Blood given before the case or elsewhere · not this case's, not added") }
            guard asks else {
                if !about(notGiven, r, text).isEmpty { return leave(notGiven, "Blood products ordered, planned or available · not given, not added") }
                return .given
            }
            let seg = segment(r)
            if !otherWords(r, seg).isEmpty {
                for m in unsureCue.all((typed as NSString).substring(with: seg)) { s.mask(shifted(m.range, seg.location)) }
                return .ask
            }
            if givenWord.first((typed as NSString).substring(with: seg)) != nil { return .given }
            let cues = unsureCues(r)
            guard !cues.isEmpty else { return .given }
            for m in cues { s.mask(m) }
            return .ask
        }
        func given(_ r: NSRange, _ text: String) -> Bool { status(r, text, asks: false) == .given }
        func add(_ key: String, _ n: Double, _ r: NSRange, _ text: String, pools: Double = 0, ordinal: String? = nil, ask: Bool = false, plus: Bool = false) {
            let p = around(r, in: text)
            let ns = text as NSString
            let piece = pieceRange(r, in: text)
            let counted = ordinal == nil && key != BloodProducts.cellSaver
            let total = counted && (totalBefore.first(p.before) != nil || totalAfter.first(p.after) != nil)
            var stated: Double?
            s.mask(r)
            if total {
                for m in totalWord.all(ns.substring(with: piece)) { s.mask(shifted(m.range, piece.location)) }
            } else if counted {
                // A total written beside the count ("2 PRBC (total 4)"): kept to check, and not left as unread text.
                for m in statedTotal.all(ns.substring(with: piece)) {
                    let at = shifted(m.range, piece.location)
                    guard NSIntersectionRange(at, r).length == 0, let v = number(m, 1, ns.substring(with: piece)) ?? number(m, 2, ns.substring(with: piece))
                    else { continue }
                    stated = v
                    s.mask(at)
                    break
                }
            }
            let typed = (s.original as NSString).substring(with: r).trimmingCharacters(in: .whitespaces)
            mentions.append((key: key, n: n, pools: pools, at: r.location, total: total, ordinal: ordinal, stated: stated, ask: ask, typed: typed, plus: plus))
        }
        // Units per entry that can be real; cryoprecipitate in units comes 5 or more at a time.
        func plausible(_ key: String, _ n: Double) -> Bool {
            switch key {
            case "prbc", "plasma": return (1...20).contains(n)
            case "platelets": return (1...6).contains(n)
            case "wholeBlood": return (1...10).contains(n)
            case "cryo": return (5...50).contains(n)
            default: return false
            }
        }
        /// Reads one mention; true when it used the range (added, or shown as not given), so no other reading takes it.
        func entry(_ key: String, _ n: Double, unit: String?, _ r: NSRange, _ text: String, plus: Bool = false) -> Bool {
            guard n == n.rounded() else { return false }
            let st = status(r, text)
            guard st != .notGiven else { return (s.text as NSString).substring(with: r).trimmingCharacters(in: .whitespaces).isEmpty }
            let u = (unit ?? "").lowercased()
            if key == "cryo" {
                if u.hasPrefix("pool") {
                    guard (1...5).contains(n) else { return false }
                    add(key, n * 5, r, text, pools: n, ask: st == .ask, plus: plus)
                    return true
                }
                // "2 cryo" could be units or pools: not read.
                if n < 5 {
                    s.mask(r)
                    out.skip("Cryo " + NumText.short(n) + " · units or pools? Write “2 pools cryo” or “cryo 10”")
                    return true
                }
            }
            guard plausible(key, n) else { return false }
            add(key, n, r, text, ask: st == .ask, plus: plus)
            return true
        }

        // "PRBC 3rd unit": one more.
        var text = s.text
        for (rx, n, w, u) in [(ordinalAfter, 2, 1, 3), (ordinalBefore, 1, 3, 2), (unitNumber, 2, 3, 1)] {
            text = s.text
            for m in rx.all(text) {
                guard let o = group(m, n, text), let v = Int(o), (1...30).contains(v), let word = group(m, w, text) else { continue }
                let key = productKey(word)
                let matched = (text as NSString).substring(with: m.range)
                let suffix = matched.range(of: #"(?<=\d)(?:st|nd|rd|th)"#, options: [.regularExpression, .caseInsensitive])
                    .map { String(matched[$0]).lowercased() } ?? "th"
                let unit = (group(m, u, text) ?? "unit").lowercased()
                let ordinal = rx.pattern == unitNumber.pattern ? unit + " " + o : o + suffix + " " + unit
                let st = status(m.range, text)
                guard st != .notGiven else { continue }
                if key == "cryo" {
                    s.mask(m.range)
                    out.skip("Cryo " + ordinal + " · units or pools? Write “1 pool cryo” or “cryo 5”")
                    continue
                }
                guard key != BloodProducts.cellSaver else { continue }
                add(key, 1, m.range, text, ordinal: ordinal, ask: st == .ask)
            }
        }
        // "PRBC 3 of 4", "PRBC 3/4": unit 3 of 4, one more. "3 of 4 PRBC": unit 3, or three of the four? Not read.
        text = s.text
        for m in ofAfter.all(text) {
            guard let word = group(m, 1, text), let o = group(m, 2, text), let all = group(m, 3, text), let v = Int(o), let t = Int(all),
                  (1...30).contains(v), v <= t else { continue }
            let key = productKey(word)
            let st = status(m.range, text)
            guard st != .notGiven else { continue }
            if key == "cryo" {
                s.mask(m.range)
                out.skip("Cryo unit " + o + " of " + all + " · units or pools? Write “1 pool cryo” or “cryo 5”")
                continue
            }
            add(key, 1, m.range, text, ordinal: "unit " + o + " of " + all, ask: st == .ask)
        }
        text = s.text
        for m in ofBefore.all(text) {
            guard let o = group(m, 1, text), let all = group(m, 2, text), let word = group(m, 3, text) else { continue }
            // "unit 3 of 4 PRBC": the unit, one more.
            if let u = unitWordBefore.first((text as NSString).substring(to: m.range.location)), let v = Int(o), let t = Int(all), v <= t,
               productKey(word) != "cryo" {
                let r = NSRange(location: u.range.location, length: m.range.location + m.range.length - u.range.location)
                let st = status(r, text)
                guard st != .notGiven else { continue }
                add(productKey(word), 1, r, text, ordinal: "unit " + o + " of " + all, ask: st == .ask)
                continue
            }
            s.mask(m.range)
            let name = BloodProducts.units.first(where: { $0.id == productKey(word) })?.short ?? word
            out.skip(o + " of " + all + " " + name + " · unit " + o + ", or " + o + " units? Write “" + name + " +1” or “" + name + " +" + o + "”")
        }

        text = s.text
        let candidates: [(m: NSTextCheckingResult, after: Bool)] = bloodBefore.all(text).map { (m: $0, after: false) }
            + bloodAfter.all(text).map { (m: $0, after: true) }
        func productRange(_ c: (m: NSTextCheckingResult, after: Bool)) -> NSRange { c.m.range(at: c.after ? 1 : 4) }
        /// Written product first: the piece's first product has no count before it.
        func productFirst(_ piece: NSRange) -> Bool {
            let inPiece = candidates.filter { NSLocationInRange(productRange($0).location, piece) }
            guard let at = inPiece.map({ productRange($0).location }).min() else { return false }
            return !inPiece.contains { !$0.after && productRange($0).location == at }
        }
        var taken: [NSRange] = []
        for preferred in [true, false] {
            for cand in candidates.sorted(by: { $0.m.range.location < $1.m.range.location }) {
                let m = cand.m
                guard (productFirst(pieceRange(m.range, in: text)) == cand.after) == preferred,
                      !taken.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) else { continue }
                // Both patterns: the count is group 2 and the unit or pool word group 3; the product is 1 after, 4 before.
                guard let word = group(m, cand.after ? 1 : 4, text), let n = number(m, 2, text) else { continue }
                let unit = group(m, 3, text)
                let key = productKey(word)
                // "plt 96" is a count: a platelet dose is written 1 to 4.
                if cand.after, key == "platelets", n > 4 { continue }
                // "+2 FFP", "PRBC +2": added to the total; a count without "+" is the case total.
                let plus: Bool
                if cand.after {
                    let gap = NSRange(location: m.range(at: 1).location + m.range(at: 1).length,
                                      length: m.range(at: 2).location - (m.range(at: 1).location + m.range(at: 1).length))
                    plus = gap.length > 0 && (text as NSString).substring(with: gap).contains("+")
                } else {
                    plus = group(m, 1, text)?.contains("+") ?? false
                }
                if entry(key, n, unit: unit, m.range, text, plus: plus) { taken.append(m.range) }
            }
        }

        // Cell saver: the volume returned, not the volume processed.
        for rx in [cellSaverBefore, cellSaverAfter] {
            text = s.text
            for m in rx.all(text) {
                guard let n = number(m, 1, text), (25...5000).contains(n) else { continue }
                let rest = (text as NSString).substring(from: m.range.location + m.range.length)
                if let p = processedAfter.first(rest) {
                    s.mask(NSRange(location: m.range.location, length: m.range.length + p.range.length))
                    out.skip("Cell saver " + NumText.short(n) + " mL processed · the volume returned is what is added")
                    continue
                }
                guard given(m.range, text) else { continue }
                let before = (text as NSString).substring(to: m.range.location).trimmingCharacters(in: .whitespaces)
                add(BloodProducts.cellSaver, n, m.range, text, plus: (text as NSString).substring(with: m.range).contains("+") || before.hasSuffix("+"))
            }
        }
        if cellSaverWord.first(s.original) != nil {
            text = s.text
            for m in cellSaverReturned.all(text) {
                guard let n = number(m, 1, text), (25...5000).contains(n), given(m.range, text) else { continue }
                add(BloodProducts.cellSaver, n, m.range, text)
            }
        }

        var running: [String: Double] = [:]
        var counts: [String: Int] = [:]
        var asked: [String: Int] = [:]
        /// Products already mentioned in the line: a later count without "+" adds to the first (1.8.1).
        var mentioned: Set<String> = []
        for m in mentions.sorted(by: { $0.at < $1.at }) {
            // Maybe not given yet: "2 PRBC given?", filed only once answered given.
            if m.ask {
                let q = (asked[m.key] ?? 0) + 1
                asked[m.key] = q
                let a = PatientNote.question(bloodQuestion + m.key + (q > 1 ? ":" + String(q) : ""), m.typed,
                                             value: NumText.short(m.n) + (m.ordinal.map { " " + $0 } ?? ""),
                                             options: [AbbreviationMeaning("given", id: bloodGiven), AbbreviationMeaning("not given yet", id: bloodNotYet)],
                                             usual: bloodGiven, c.choices)
                out.questions.append(a.question)
                guard a.answer == bloodGiven else { continue }
            }
            let isCellSaver = m.key == BloodProducts.cellSaver
            let name = isCellSaver ? "Cell saver" : (BloodProducts.units.first(where: { $0.id == m.key })?.short ?? m.key)
            let have = (c.record.fluids[m.key] ?? 0) + (running[m.key] ?? 0)
            // A count is the case total (1.8.1): written as the total, or the product's first count in the line without
            // "+". "+2", an ordinal ("3rd unit") and a count with its total beside it ("2 PRBC (total 4)") add.
            let first = !mentioned.contains(m.key)
            mentioned.insert(m.key)
            let isTotal = m.total || (first && !m.plus && m.ordinal == nil && m.stated == nil)
            var n = m.n
            var note: String?
            var label: String
            if isTotal {
                // Only what makes the total: the change is the difference from what is recorded.
                n = m.n - have
                guard n != 0 else {
                    out.skip(name + " total " + NumText.short(m.n) + " · already recorded")
                    continue
                }
                guard m.n <= (isCellSaver ? 20000 : 199) else { continue }
                label = totalLabel(name, m.key, total: m.n, was: have)
            } else {
                guard have + n <= (isCellSaver ? 20000 : 199) else { continue }
                label = name + " +" + NumText.short(n) + (isCellSaver ? " mL" : "")
            }
            running[m.key] = (running[m.key] ?? 0) + n
            let k = (counts[m.key] ?? 0) + 1
            counts[m.key] = k
            if m.pools > 0 {
                label += " (" + NumText.short(m.pools) + " pool" + (m.pools == 1 ? "" : "s") + ")"
                note = poolNote
            }
            if let o = m.ordinal {
                label += " (" + o + ")"
                note = (o.hasPrefix("unit") || o.hasPrefix("bag") ? "U" + o.dropFirst() : "The " + o) + ": one more."
            }
            if let stated = m.stated, stated != have + n {
                note = "The line says " + NumText.short(stated) + " in all; with this, the record has " + NumText.short(have + n) + "."
            }
            out.add(PatientNoteFinding(id: "blood:" + m.key + (k > 1 ? ":" + String(k) : ""), section: intraop, label: label,
                                       change: .blood(m.key, n), note: note))
        }
    }

    /// The record's fluid fields counted in millilitres (PatientRecord.fluids), the rest in units or doses.
    static let millilitreKeys: Set<String> = [BloodProducts.cellSaver, "crystalloid", "colloid", "ebl", "uop"]

    /// "units", "doses" (platelets), "mL".
    static func fluidUnit(_ key: String, _ n: Double) -> String {
        if millilitreKeys.contains(key) { return "mL" }
        return (key == "platelets" ? "dose" : "unit") + (n == 1 ? "" : "s")
    }

    /// A total's chip: "PRBC: total 2 units (was 1)", "EBL: total 500 mL"; what was recorded only when there was some.
    static func totalLabel(_ name: String, _ key: String, total: Double, was: Double) -> String {
        name + ": total " + NumText.short(total) + " " + fluidUnit(key, total) + (was > 0 ? " (was " + NumText.short(was) + ")" : "")
    }

    // MARK: Fluids in and out (1.8.1)

    /// The fluid fields of the case (PatientRecord.fluids, in mL), what the bar calls them, the words for them, and the
    /// volumes that can be real. Albumin needs mL, L or a volume of 25 or more: "albumin 3.1" is the lab.
    static let fluidKinds: [(key: String, name: String, words: String, range: ClosedRange<Double>)] = [
        ("crystalloid", "Crystalloid",
         #"crystalloids?|lactated ringer'?s?|ringer'?s? lactate|lr|rl|ns|normal saline|0\.9\s*%?\s*(?:saline|ns)|plasma-?lyte|isolyte|normosol|ivf|iv fluids?"#,
         25...30000),
        ("colloid", "Colloid", #"(?:(?:4|5|20|25)\s*%\s*)?(?:albumin|alb|colloids?|hespan|hextend|hetastarch|voluven)(?:\s*(?:4|5|20|25)\s*%)?"#, 25...5000),
        ("ebl", "EBL", #"ebl|estimated blood loss|blood loss"#, 5...30000),
        ("uop", "Urine", #"uop|urine output|urine|u/o"#, 5...20000),
    ]
    /// "LR 1000", "LR: +1 L", "EBL 500 mL", "UOP 300". Group 1 the name, 2 a "+", 3 the volume, 4 its unit.
    static let fluidAfter: [NoteRx] = fluidKinds.map {
        NoteRx(#"(?<![A-Za-z0-9])("# + $0.words + #")(?![A-Za-z])\s*(?:[:=~]|was|of|is)?\s*(\+\s*)?(\d{1,2},\d{3}|\d+(?:\.\d+)?)\s*(ml|cc|l|liters?|litres?)?(?![\d.]|[A-Za-z]|\s*%|\s*/|\s*(?:ml|cc|l|liters?|litres?|mg|mcg|g|gm|kg|meq|mmol|units?|u)\b)"#)
    }
    /// "1 L LR", "+500 mL albumin", "300 mL urine": the unit is needed. Group 1 a "+", 2 the volume, 3 its unit, 4 the name.
    static let fluidBefore: [NoteRx] = fluidKinds.map {
        NoteRx(#"(?<![\w.])(\+\s*)?(\d{1,2},\d{3}|\d+(?:\.\d+)?)\s*(ml|cc|l|liters?|litres?)\s+(?:of\s+)?("# + $0.words + #")(?![A-Za-z])"#)
    }
    static let fluidQuestion = "quick:fluid:"
    static let fluidLitres = "fluid-l"

    /// Crystalloid and colloid given, blood loss and urine: into the case's fluid fields, as the blood products are. A
    /// volume is the case total unless written with "+" (or after the kind's first in the line); the chip says which
    /// ("EBL: total 500 mL (was 300)"). A small number with no unit ("LR 2") is asked: litres, or left out.
    private static func readFluids(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        var mentions: [(key: String, v: Double, plus: Bool, at: Int, range: NSRange)] = []
        for (i, kind) in fluidKinds.enumerated() {
            for (rx, after) in [(fluidBefore[i], false), (fluidAfter[i], true)] {
                let text = s.text
                for m in rx.all(text) {
                    let ns = text as NSString
                    guard let raw = group(m, after ? 3 : 2, text) else { continue }
                    let p = around(m.range, in: text)
                    // "no LR", "EBL minimal"; planned or waiting ("will give 1 L LR", "albumin available"): not given.
                    if pieceNegation.first(p.before) != nil || notGiven.first(p.before + " " + p.after) != nil { continue }
                    guard var v = num(raw.replacingOccurrences(of: ",", with: "")) else { continue }
                    let unit = group(m, after ? 4 : 3, text)?.lowercased()
                    let plus = group(m, after ? 2 : 1, text) != nil
                    if let u = unit, u.hasPrefix("l") {
                        guard v <= 30 else { continue }
                        v *= 1000
                    } else if unit == nil, v < 25 {
                        // Albumin's lab value, not a volume.
                        if kind.key == "colloid" { continue }
                        let typed = ns.substring(with: m.range).trimmingCharacters(in: .whitespaces)
                        let value = NumText.short(v)
                        let asked = PatientNote.question(fluidQuestion + kind.key, typed, value: value,
                                                         options: [AbbreviationMeaning(value + " L", id: fluidLitres)], usual: "", c.choices)
                        if !out.questions.contains(where: { $0.id == asked.question.id }) { out.questions.append(asked.question) }
                        s.mask(m.range)
                        s.certain.append(m.range)
                        guard asked.answer == fluidLitres else { continue }
                        v *= 1000
                    }
                    guard kind.range.contains(v) else { continue }
                    s.mask(m.range)
                    s.certain.append(m.range)
                    mentions.append((key: kind.key, v: v, plus: plus, at: m.range.location, range: m.range))
                }
            }
        }
        var running: [String: Double] = [:]
        var counts: [String: Int] = [:]
        for m in mentions.sorted(by: { $0.at < $1.at }) {
            guard let kind = fluidKinds.first(where: { $0.key == m.key }) else { continue }
            let have = (c.record.fluids[m.key] ?? 0) + (running[m.key] ?? 0)
            let isTotal = !m.plus && counts[m.key] == nil
            let n = isTotal ? m.v - have : m.v
            if isTotal, n == 0 {
                out.skip(kind.name + " total " + NumText.short(m.v) + " mL · already recorded")
                continue
            }
            guard have + n <= BloodProducts.fluidLimit else { continue }
            running[m.key] = (running[m.key] ?? 0) + n
            let k = (counts[m.key] ?? 0) + 1
            counts[m.key] = k
            let label = isTotal ? totalLabel(kind.name, m.key, total: m.v, was: have) : kind.name + " +" + NumText.short(n) + " mL"
            out.add(PatientNoteFinding(id: "fluid:" + m.key + (k > 1 ? ":" + String(k) : ""), section: intraop, label: label,
                                       change: .blood(m.key, n)))
        }
    }

    // MARK: Drips

    /// Drips and the unit their rate gets "by size" (QuickDrip). The eight on top are read with a bare rate ("epi 0.05");
    /// the others only when written as an infusion ("NTG gtt 50", "remi @ 0.1"). "levo" is read only once its meaning
    /// is chosen (levothyroxine 0.1 mg is a dose). The units are the Reference infusion table's (reference.json), and
    /// QuickAddTests checks them against it; the ranges are its label ranges.
    static let dripUnits: [QuickDrip] = [
        QuickDrip("epinephrine", "epinephrine", #"epinephrine|adrenaline|epi"#, unit: "mcg/min", usual: 2...40, overlap: 1...2, perKg: 0.01...1,
                  meaning: "epi-epinephrine"),
        QuickDrip("norepinephrine", "norepinephrine", #"norepinephrine|noradrenaline|norepi|levophed|(?-i:NE)"#, unit: "mcg/min", usual: 2...40,
                  overlap: 1...2, perKg: 0.01...1),
        QuickDrip("norepinephrine", "norepinephrine", #"levo"#, unit: "mcg/min", usual: 2...40, overlap: 1...2, perKg: 0.01...1,
                  meaning: "levo-norepinephrine", confirm: true),
        QuickDrip("phenylephrine", "phenylephrine", #"phenylephrine|neo-?synephrine|phenyl|neo"#, unit: "mcg/min", usual: 5...300, overlap: 2...5,
                  perKg: 0.1...2, meaning: "neo-phenylephrine"),
        QuickDrip("propofol", "propofol", #"propofol|diprivan|prop"#, unit: "mcg/kg/min", usual: 5...300, overlap: 0.01...5),
        // Vasopressin and milrinone outside their infusion range are not read as drips ("vaso 1", "milrinone 50" are boluses).
        QuickDrip("vasopressin", "vasopressin", #"vasopressin|vasostrict|vaso"#, unit: "units/min", usual: 0.01...0.2),
        QuickDrip("milrinone", "milrinone", #"milrinone|milri"#, unit: "mcg/kg/min", usual: 0.1...1),
        QuickDrip("dobutamine", "dobutamine", #"dobutamine|dobuta|dobut"#, unit: "mcg/kg/min", usual: 1...40),
        QuickDrip("dopamine", "dopamine", #"dopamine|dopa"#, unit: "mcg/kg/min", usual: 1...50),
        QuickDrip("nitroglycerin", "nitroglycerin", #"nitroglycerin|ntg|tng|nitro"#, unit: "mcg/min", usual: 5...200, bare: false),
        QuickDrip("nitroprusside", "nitroprusside", #"nitroprusside|nipride|snp"#, unit: "mcg/kg/min", usual: 0.3...10, bare: false),
        QuickDrip("esmolol", "esmolol", #"esmolol|brevibloc"#, unit: "mcg/kg/min", usual: 50...300, bare: false),
        QuickDrip("remifentanil", "remifentanil", #"remifentanil|ultiva|remi"#, unit: "mcg/kg/min", usual: 0.025...2, bare: false),
        QuickDrip("dexmedetomidine", "dexmedetomidine", #"dexmedetomidine|precedex|dexmed|dex"#, unit: "mcg/kg/h", usual: 0.2...1, bare: false,
                  meaning: "dex-dexmedetomidine"),
        QuickDrip("nicardipine", "nicardipine", #"nicardipine|cardene|nicard"#, unit: "mg/h", usual: 3...15, bare: false),
        QuickDrip("clevidipine", "clevidipine", #"clevidipine|cleviprex|clevi"#, unit: "mg/h", usual: 1...32, bare: false),
    ]
    private static let offAfter = NoteRx(#"^\s*(?:off|stopped|weaned|held|d/c'?d|discontinued)\b"#)
    /// A bolus, not a drip: "gave neo 100", "epi 10 push", "neo 100 x2", "prn", a route a drip does not take.
    static let bolusCue = NoteRx(#"\b(?:bolus(?:es|ed)?|push(?:es|ed)?|gave|given|give|prn|im|ivp|sq|subq|sc)\b|(?<![A-Za-z])[x×]\s?\d+(?!\d)(?!\s*(?:days?|d|weeks?|wks?|months?|mos?|years?|yrs?|hours?|hrs?|h)\b)|\d\s?[x×](?![A-Za-z])"#)
    /// A dose by the clock or a schedule, not a drip: "q3min", "tid", "3 times daily".
    static let scheduleCue = NoteRx(#"\b(?:tid|bid|qid|qhs|qd|qam|qpm|daily|nightly|weekly|times\s+(?:a\s+|per\s+)?(?:day|daily|week)|q\s?\d+\s*(?:h|hr|hrs|hours?|min|mins|minutes?))\b"#)
    /// A code: epinephrine and vasopressin are 1 mg and 40 unit boluses, not drips (ROSC is not a cue: infusions follow it).
    static let codeCue = NoteRx(#"(?-i:\b(?:VF|VT|PEA|ACLS|CPR|AED)\b)|(?<!full )(?<!no )\bcode(?:\s+blue)?\b(?!\s*status)|\b(?:arrest(?:ed)?|asystole|asystolic|v-?fib|vfib|v-?tach|pulseless|compressions|defib(?:rillat\w*)?)\b|\bshock(?:ed)?\s*(?:x\s*\d+\s*)?(?:at\s*)?\d+\s*j\b"#)
    /// An induction: a bare propofol number is the induction dose, not a drip ("prop 200, roc 50, fent 100").
    static let inductionCue = NoteRx(#"\b(?:induction|induced?|rsi|roc(?:uronium)?|vec(?:uronium)?|cis(?:atracurium)?|sux|succ(?:inylcholine)?|fent(?:anyl)?|sufent(?:anil)?|etomidate|etom|ketamine|midaz(?:olam)?|versed)\b|\blido(?:caine)?\s*\d+(?:\.\d+)?\s*(?:mg\b)?"#)
    static let tivaCue = NoteRx(#"\btiva\b"#)
    static let noUnitNote = "No unit written: added as written, without one."
    /// Not a drip in this piece: levodopa ("L-dopa", "L dopa"), or a local anesthetic (with its epinephrine:
    /// "lidocaine 1% with epi 1:200,000").
    static let notDrip = NoteRx(#"\b(?:levodopa|carbidopa|l[- ]?dopa|sinemet|rytary|lido(?:caine)?|ropi(?:vacaine)?|bupi(?:vacaine)?|marcaine|sensorcaine|naropin|chloroprocaine|mepivacaine|articaine|prilocaine)\b"#)

    private static func infusionFinding(_ drug: String, _ rate: String, _ c: QuickContext, note: String?) -> PatientNoteFinding {
        let label = "Infusion: " + drug + (rate.isEmpty ? "" : " at " + rate)
        if c.tab == .intraop {
            return PatientNoteFinding(id: "intraop-infusion:" + drug, section: intraop, label: label, change: .intraopInfusion(drug, rate), note: note)
        }
        return PatientNoteFinding(id: "infusion:" + drug, section: PatientNote.Part.meds, label: label, change: .infusion(drug, rate), note: note)
    }

    /// A rate written without a unit, with the unit it gets by size and the line saying so; nil when the number fits
    /// no unit. `marked`: written as an infusion ("gtt", "@"), so a number that fits none is kept as written.
    static func dripRate(_ rate: String, _ d: QuickDrip, marked: Bool) -> (rate: String, note: String)? {
        guard let v = num(rate) else { return nil }
        let typed = rate.hasPrefix(".") ? "0" + rate : rate
        switch d.fit(v) {
        case .unit(let u):
            return (typed + " " + u, "No unit written: read as " + u + ".")
        case .asTyped:
            let units = d.overlapUnits
            return (typed, units.count > 1 ? "No unit written: " + typed + " could be " + units.joined(separator: " or ") + ", so it is added as written."
                                          : noUnitNote)
        case .none:
            return marked ? (typed, noUnitNote) : nil
        }
    }

    private static func readDrips(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        for d in dripUnits {
            let text = s.text
            for m in d.rx.all(text) {
                guard let rate = group(m, 3, text), num(rate) != nil else { continue }
                let marked = m.range(at: 2).location != NSNotFound
                if !d.bare && !marked { continue }
                if let meaning = d.meaning {
                    // A meaning confirmed for another value ("levo" chosen at 0.1, now 0.2) is asked again.
                    let key = c.abbreviation(at: m.range(at: 1))?.choiceKey ?? ""
                    if d.confirm, !key.isEmpty {
                        out.valueKeys[key] = rate
                        if let tied = c.choices[key + "@value"], tied != rate {
                            out.stale.insert(key)
                            continue
                        }
                    }
                    if !c.means(meaning, at: m.range(at: 1), confirmed: d.confirm) { continue }
                }
                let p = around(m.range, in: text)
                let piece = p.before + " " + p.after
                if pieceNegation.first(p.before) != nil || offAfter.first(p.after) != nil || bolusCue.first(piece) != nil
                    || notDrip.first(piece) != nil || scheduleCue.first(piece) != nil {
                    continue
                }
                // An induction sequence's propofol, and a code's epinephrine or vasopressin, are boluses.
                if d.drug == "propofol", !marked, tivaCue.first(s.original) == nil, inductionCue.first(s.original) != nil { continue }
                // In a code, only an infusion-sized number is read: epinephrine of weight-based size (code doses are 1 mg,
                // push-dose epinephrine 10–20 mcg) or vasopressin in units/min.
                if d.drug == "epinephrine" || d.drug == "vasopressin", codeCue.first(s.original) != nil, let v = num(rate),
                   d.fit(v) != .unit(d.drug == "epinephrine" ? d.perKgUnit : d.unit) { continue }
                s.mask(m.range)
                if let r = dripRate(rate, d, marked: marked) {
                    out.add(infusionFinding(d.drug, r.rate, c, note: r.note))
                } else {
                    let typed = (s.original as NSString).substring(with: m.range).trimmingCharacters(in: .whitespaces)
                    out.skip("“" + typed + "” · fits no usual rate without a unit, not added")
                }
            }
        }
    }

    /// A piece written as a drip: "gtt", "drip", "infusion", "@", or a rate per minute or hour.
    static let dripMark = NoteRx(#"\b(?:gtts?|drips?|infusions?)\b|@|/\s*(?:min|minute|h|hr|hour)\b"#)

    /// The other drips (1.8.1), by the Infusions groups' own reader (InfusionEntry): a piece written as a drip ("amio gtt
    /// 1 mg/min", "iso @ 2", "TXA infusion 1 mg/kg/h") whose drug is on the infusion list but not one readDrips reads
    /// (QuickAdd.dripUnits keeps those, with their bolus and code rules). A drip the note reader names in full ("heparin
    /// infusion at 1000 units/h") is left to it, as before. The rate and unit are as typed; with no unit, the reader's own
    /// questions ("drug:<word>", "unit:<drugID>:<rate>") are asked and nothing is added until they are answered.
    private static func readMarkedDrips(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        let text = s.text
        let ns = text as NSString
        var pieces: [NSRange] = []
        var start = 0
        for i in 0..<ns.length where ns.character(at: i) == 44 || ns.character(at: i) == 59 {
            pieces.append(NSRange(location: start, length: i - start))
            start = i + 1
        }
        pieces.append(NSRange(location: start, length: ns.length - start))
        let readHere = Set(dripUnits.map(\.reference))
        for r in pieces {
            let t = ns.substring(with: r).trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, dripMark.first(t) != nil, PatientNote.infusionRx.first(t) == nil,
                  pieceNegation.first(t) == nil, bolusCue.first(t) == nil, scheduleCue.first(t) == nil else { continue }
            let reading = InfusionEntry.read(t, choices: c.choices)
            let unanswered = InfusionEntry.read(t)
            guard reading.unknown.isEmpty, !reading.items.isEmpty || !reading.questions.isEmpty else { continue }
            // The drugs the piece names, through its items and questions: one readDrips reads is left to it.
            var drugs = reading.items.map(\.drugID)
            for q in unanswered.questions + reading.questions {
                if q.id.hasPrefix("drug:") { drugs += q.options.map(\.id) } else { drugs.append(String(q.id.split(separator: ":").dropFirst().first ?? "")) }
            }
            guard !drugs.contains(where: { readHere.contains($0) }) else { continue }
            s.mask(r)
            s.certain.append(r)
            // Each question once: answered (shown with its answer) or not.
            var asked: [String] = []
            for q in unanswered.questions.filter({ c.choices[$0.id] != nil }) + reading.questions where !asked.contains(q.id) {
                asked.append(q.id)
                let options = q.options.map { AbbreviationMeaning($0.text, id: $0.id) }
                out.questions.append(PatientNote.question(q.id, q.label, value: "", options: options, usual: "", c.choices).question)
            }
            for it in reading.items {
                out.add(infusionFinding(it.drug.lowercasedFirst, it.rate, c, note: it.note))
            }
        }
    }

    // MARK: The planned procedure

    /// Planned without "for": "planned lap chole", "Plan: L TKA" (a procedure from the list must follow).
    private static let plannedLead = NoteRx(#"(?:^|[,;.]\s*)(?:planned|plan|scheduled|booked|posted)\s*:?\s+(?!for\b)"#)
    /// The start of the line, past the age and sex ("68M", "72 yo F").
    private static let lineLead = NoteRx(#"^\s*(?:\d{1,3}\s*(?:yo|y/o|y\.o\.?|-?year-old|yrs?)?\s*(?:M|F|male|female|man|woman)\b\s*[,:\-–]?\s*)?"#)
    private static let lastFor = NoteRx(#"\bfor\b"#)
    /// An aneurysm opening the line is history ("AAA 5.2 cm, HTN"): only "AAA repair" and the like are planned without
    /// "for". Since 1.8.3 the procedure list reads neither "AAA" nor a rupture alone ("rAAA", "ruptured AAA") as a repair
    /// (Ben: AAA is the diagnosis, and it says neither open nor EVAR), so a rupture opening the line is filed in the
    /// history only; "ruptured AAA repair" is tonight's repair, with the rupture filed as well (take).
    /// 1.9: a hiatal or paraesophageal hernia opening the line is the History item too (the note reader's "hiatal-hernia"); only
    /// "hiatal hernia repair" and the like are planned without "for".
    private static let aortaHistoryLead = NoteRx(#"^(?:(?-i:AAA)\b(?!\s*(?:repair|open|graft|resection))|(?:hiatal|hiatus|para-?o?esophageal) hernia\b(?!\s*(?:repair|surgery|reduction|fundoplication)))"#)
    /// A ruptured AAA named in the planned procedure: the ASA V history item goes in with it.
    private static let rupturedAAA = NoteRx(#"(?-i:\brAAA\b)|\bruptured (?:(?-i:AAA)\b|abdominal aortic aneurysm)"#)
    private static let urgencyWord = NoteRx(#"\b(?:elective|urgent|emergent|emergency|semi-?urgent|stat|time[- ]sensitive)\b"#)
    /// A procedure from the past, not planned ("CABG 2015", "s/p", "years ago").
    private static let pastWords = NoteRx(#"\b(?:19|20)\d\d\b|\bago\b|\b(?:s/p|status post|prior|previous|history|hx|h/o|remote)\b"#)
    /// "allergy" right after the name that opens the line (1.11): "PCN allergy" is penicillin, the allergy reader's, not a
    /// nephrostomy.
    static let allergyAfterName = NoteRx(#"^\s*allerg(?:y|ies)\b"#)
    /// Words that join procedures or detail one: "×3", "+", "possible open", "L4-5".
    private static let detailWord = NoteRx(#"^(?:x\d{1,2}|×\d{1,2}|×|x|\d{1,2}|\+|&|and|/|with|w/|plus|possible|poss|open|conversion|converted|to|redo|re-do|robotic|robot|robot-assisted|assisted|lap|laparoscopic|minimally|invasive|mini|left|right|bilateral|l|r|lt|rt|bilat|b/l|elective|urgent|emergent|emergency|stat|staged|single|double|triple|quadruple|vessel|level|levels|[a-z]\d{1,2}(?:-[a-z]?\d{1,2})?)$"#)

    private static func readProcedure(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut, midLineFor: Bool = true) {
        let text = s.text
        let ns = text as NSString
        // "for …" after the patient, "scheduled for …", "Procedure: …", or a line that opens with "for": the note
        // reader's own patterns.
        let contexts: [(NoteRx, Bool)] = [(PatientNote.procedureHeaderRx, false), (PatientNote.procedureRx, false),
                                          (PatientNote.procedurePersonRx, true), (PatientNote.procedureLeadRx, false)]
        for (index, (rx, person)) in contexts.enumerated() {
            guard let m = rx.first(text), m.numberOfRanges > 1 else { continue }
            let g = m.range(at: 1)
            // 1.12: "68M for ..." and a line that opens with "for" are read as typed (the patient's identifiers masked): when a lab,
            // a vital or the like before the "for" was read and masked, "Hgb 7.2 for transfusion" and "73M Hgb 7.2 for ..." are
            // not the patient and "for".
            if index >= 2, g.location != NSNotFound, g.location <= (s.baseline as NSString).length {
                let upTo = NSRange(location: m.range.location, length: g.location - m.range.location)
                guard (s.baseline as NSString).substring(with: upTo) == ns.substring(with: upTo) else { continue }
            }
            guard g.location != NSNotFound, let p = segment(g, in: text, typed: true) else { return }
            // 1.12: "for 3 days", "for 8 hours" say how long, not what operation.
            guard durationFirst.first(p.text) == nil else { return }
            // The intro goes with it ("scheduled for", "Procedure:"), but not the patient ("68M") nor the urgency.
            let introStart: Int
            if person, let f = lastFor.all(ns.substring(with: NSRange(location: m.range.location, length: g.location - m.range.location))).last {
                introStart = m.range.location + f.range.location
            } else {
                introStart = m.range.location
            }
            let intro = NSRange(location: introStart, length: g.location - introStart)
            let urgency = urgencyWord.all(ns.substring(with: intro)).map { shifted($0.range, introStart) }
            var cut = introStart
            for u in urgency {
                s.mask(NSRange(location: cut, length: u.location - cut))
                cut = u.location + u.length
            }
            s.mask(NSRange(location: cut, length: g.location - cut))
            return take(p, &s, c, &out)
        }
        if let m = plannedLead.first(text) {
            let g = NSRange(location: m.range.location + m.range.length, length: ns.length - m.range.location - m.range.length)
            if let p = segment(g, in: text, typed: false) {
                s.mask(NSRange(location: m.range.location, length: g.location - m.range.location))
                return take(p, &s, c, &out)
            }
        }
        // A procedure from the list opening the line, on the Preoperative tab (not lines and devices, a header such as
        // "TEE:", nor one from the past).
        // The line as typed decides what opens it: text another reader took is not an opening.
        guard c.tab == .preop, let m = lineLead.first(s.original) else { return }
        let lead = m.range.location + m.range.length
        let g = NSRange(location: lead, length: ns.length - lead)
        guard g.length > 0, let p = segment(g, in: text, typed: false),
              stripped(urgencyWord, (s.original as NSString).substring(with: NSRange(location: lead, length: p.range.location - lead))).isEmpty
        else { return midLineFor ? readFor(&s, c, &out) : () }
        let named = ns.substring(with: p.range)
        let next = p.range.location + p.range.length < ns.length ? ns.substring(with: NSRange(location: p.range.location + p.range.length, length: 1)) : ""
        let rest = ns.substring(with: pieceRange(p.range, in: text))
        guard PatientNote.deviceCue.first(named) == nil, PatientNote.tubeCue.first(named) == nil, next != ":",
              pastWords.first(rest) == nil, aortaHistoryLead.first(named) == nil,
              allergyAfterName.first(ns.substring(from: p.range.location + p.range.length)) == nil else { return midLineFor ? readFor(&s, c, &out) : () }
        take(p, &s, c, &out)
    }

    /// 1.12 (Ben: "for ___" typed in the bar did not fill the procedure): a "for" in the middle of a line that introduces the
    /// operation, on the Preoperative tab, for the lines the readers above leave: "73M with HF for ECMO cannulation",
    /// "HTN, DM2, for TAVR", "68M, HTN, for lap chole", "68yoM for lap chole", "male 68 for TKA", "pt is for CABG", "here for AVR".
    /// Right after the patient ("68yoM", "pt is", "here") what follows is the procedure as typed, as it is after "68M for";
    /// after any other words it is read only when it begins with a procedure from the list (with the detail words before it that
    /// `segment` allows), because "for" there usually gives a reason: "on apixaban for AF", "steroids for asthma",
    /// "admitted for chest pain", "NPO for 8 hours". A piece that says the patient is on, had, or is taking something, or that
    /// names an allergy, is not read, and nor is a procedure told as past after "for".
    private static let forIntro = NoteRx(#"\bfor\s+(?:an?\s+|the\s+|his\s+|her\s+)?(?:elective\s+|urgent\s+|emergent\s+|emergency\s+|semi-?urgent\s+)?"#)
    /// A word of the patient's introduction ("68", "68yoM", "73 yo man", "pt", "is", "here"), one at a time.
    private static let introWord = NoteRx(#"^(?:\d{1,3}(?:-?(?:yo|y/o|yrs?|years?|year-old))?(?:m|f|male|female|man|woman)?|(?:yo|y/o|y\.o\.?|yrs?|years?|year-old|old|male|female|man|woman|boy|girl|gentleman|lady|m|f|pt|patient|is|a|an|the|here|presenting|scheduled|booked|now))$"#)
    /// Words in the piece before a "for" that make what follows a reason or an item of the history, not the operation.
    private static let notPlannedBefore = NoteRx(#"\b(?:on|taking|takes|started|s/p|status post|post|post-op|had|hx|h/o|history|prior|previous|admitted|admit|treated|receiving|npo|follows|followed|seen|ago)\b|allerg|intoleran"#)
    /// How long, after a "for": "3 days", "8 hours".
    /// After a mid-line "for" the operation is told as past also by "last year", "previously" and the like ("GI consulted for EGD last
    /// year"): `pastWords` and the ways of saying how long ago.
    private static let pastAfterFor = NoteRx(#"\blast (?:year|month|week|decade|summer|winter|spring|fall)\b|\bpreviously\b|\bin the past\b|\b(?:years?|months?|weeks?|decades?) back\b|\b(?:19|20)\d\d\b|\bago\b|\b(?:s/p|status post|prior|previous|history|hx|h/o|remote)\b"#)
    /// A lone "h" or "d" is a unit only when no word follows it: "for 8 h" and "for 3 d." say how long, "for 3D TEE" and "for 2D
    /// echo" name the study.
    private static let durationFirst = NoteRx(#"^\d+(?:\.\d+)?\s*(?:(?:min|mins|minutes?|hrs?|hours?|days?|weeks?|wks?|months?|mos?|years?|yrs?)\b|[hd]\b(?!\s*[a-z]))"#)

    private static func readFor(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        let text = s.text
        let ns = text as NSString
        for m in forIntro.all(text) {
            let forStart = m.range.location
            let g = NSRange(location: forStart + m.range.length, length: ns.length - forStart - m.range.length)
            guard g.length > 0 else { continue }
            // What stood before the "for" is judged as typed (only the patient's identifiers masked), not as the readers above left
            // it: a lab or a vital they took ("Hgb 7.2 for transfusion") is not the patient, and a word of theirs that says "on" or
            // "ago" still counts.
            let typedLine = s.baseline as NSString
            let before = typedLine.length >= forStart ? typedLine.substring(to: forStart) : ns.substring(to: forStart)
            let piece = before.components(separatedBy: CharacterSet(charactersIn: ",;")).last ?? before
            guard notPlannedBefore.first(piece) == nil else { continue }
            let typed = words(before, from: before.startIndex, to: before.endIndex).allSatisfy { introWord.first($0.0) != nil }
            guard let p = segment(g, in: text, typed: typed), durationFirst.first(p.text) == nil else { continue }
            if !typed {
                let pr = pieceRange(p.range, in: text)
                let rest = ns.substring(with: NSRange(location: p.range.location, length: pr.location + pr.length - p.range.location))
                guard pastAfterFor.first(rest) == nil,
                      allergyAfterName.first(ns.substring(from: p.range.location + p.range.length)) == nil else { continue }
            }
            // The "for" goes with it, not the urgency (left for the note reader), as in readProcedure.
            let intro = NSRange(location: forStart, length: g.location - forStart)
            var cut = forStart
            for u in urgencyWord.all(ns.substring(with: intro)).map({ shifted($0.range, forStart) }) {
                s.mask(NSRange(location: cut, length: u.location - cut))
                cut = u.location + u.length
            }
            s.mask(NSRange(location: cut, length: g.location - cut))
            return take(p, &s, c, &out)
        }
    }

    /// 1.12: the procedure the list would give for words it does not read whole ("axillary imp"): the Planned Procedure & Anesthetic
    /// box's search offers it, and the bar used to file the words as typed, so the box showed free text. Only when the words are two or
    /// more and each begins the same word of a listed name or synonym (the last may be cut short); one word, or a diagnosis alone,
    /// stays as typed.
    private static func listedName(_ text: String) -> String? {
        func split(_ x: String) -> [String] { x.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }
        let typed = split(text)
        guard typed.count >= 2, (typed.last?.count ?? 0) >= 3, typed.joined().count >= 6,
              PlannedProcedure.parse(text).allSatisfy({ $0.catalogID == nil }), !ProcedureCatalog.isDiagnosisOnly(text) else { return nil }
        // Only when the words mean ONE listed procedure: "mitral valve" begins a repair, a replacement and a clip, and the bar
        // does not choose among them (the words stay as typed). A name the words run the whole length of ("aortic valve repl" for
        // "Aortic valve replacement") is meant before a longer one that merely begins with them.
        var whole: [String] = [], begun: [String] = []
        for p in ProcedureCatalog.search(text, limit: 12) where p.ask == nil {
            var best: Int?
            for form in [p.name] + p.synonyms where !p.caseSensitive.contains(form) {
                let w = split(form)
                guard w.count >= typed.count else { continue }
                let begins = typed.indices.allSatisfy { i in i == typed.count - 1 ? w[i].hasPrefix(typed[i]) : w[i] == typed[i] }
                if begins { best = min(best ?? Int.max, w.count) }
            }
            guard let best else { continue }
            if best == typed.count { if !whole.contains(p.name) { whole.append(p.name) } } else if !begun.contains(p.name) { begun.append(p.name) }
        }
        if whole.count == 1 { return whole[0] }
        if whole.isEmpty, begun.count == 1 { return begun[0] }
        return nil
    }

    /// The procedure in a stretch of the line: cut where the note reader cuts it, then kept to the procedures from the
    /// list and the words that join or detail them ("lap chole HTN" is a cholecystectomy). Words before the first one
    /// are kept only after "for" (a procedure as typed), and text the list does not know only then.
    private static func segment(_ g: NSRange, in text: String, typed: Bool) -> (range: NSRange, text: String)? {
        let ns = text as NSString
        var seg = ns.substring(with: g)
        if let cut = PatientNote.procedureCut.first(seg) { seg = (seg as NSString).substring(to: cut.range.location) }
        let matches = ProcedureCatalog.parse(seg).filter { $0.range.upperBound <= seg.endIndex }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        var lo = seg.startIndex
        var hi = seg.endIndex
        if let first = matches.first {
            if !typed {
                // From the list, and opening the stretch: before it only the urgency (left for the note reader) or words
                // that detail it ("redo", "robotic"; a side written before it is part of the match).
                var start: String.Index?
                for (w, r) in words(seg, from: seg.startIndex, to: first.range.lowerBound) {
                    if start == nil, urgencyWord.first(w) != nil { continue }
                    guard detailWord.first(w.lowercased()) != nil else { return nil }
                    if start == nil { start = r.lowerBound }
                }
                lo = start ?? first.range.lowerBound
            }
            var end = first.range.upperBound
            var k = 1
            while true {
                let nextStart = k < matches.count ? matches[k].range.lowerBound : seg.endIndex
                var detailEnd = end
                var clean = true
                for (w, r) in words(seg, from: end, to: nextStart) {
                    if detailWord.first(w.lowercased()) != nil { detailEnd = r.upperBound } else { clean = false; break }
                }
                if k < matches.count && clean {
                    end = matches[k].range.upperBound
                    k += 1
                    continue
                }
                end = detailEnd
                break
            }
            hi = end
        } else if !typed {
            return nil
        }
        let t = String(seg[lo..<hi]).trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;-"))
        guard t.filter(\.isLetter).count >= 3, t.count <= 120, let r = seg.range(of: t, range: lo..<hi) else { return nil }
        return (shifted(NSRange(r, in: seg), g.location), t)
    }

    /// The words between two places in a string, each without the punctuation around it, with its range.
    private static func words(_ s: String, from: String.Index, to: String.Index) -> [(String, Range<String.Index>)] {
        var out: [(String, Range<String.Index>)] = []
        var i = from
        while i < to {
            while i < to, s[i].isWhitespace { i = s.index(after: i) }
            guard i < to else { break }
            let start = i
            while i < to, !s[i].isWhitespace { i = s.index(after: i) }
            let w = String(s[start..<i]).trimmingCharacters(in: CharacterSet(charactersIn: "(),.:;"))
            if !w.isEmpty { out.append((w, start..<i)) }
        }
        return out
    }

    /// The Past Surgical History bar (1.10): each operation in the line, with its date, as the lines after a "PSH:" header
    /// are read (an operative word, an eponym or the procedure list's name; a diagnosis is not one), each its own entry.
    /// What is read is masked, so nothing else reads it again.
    ///
    /// Review 1.10: the masking had two side effects 1.9 did not have. (1) An aside after an operation ("under GA",
    /// "spinal") was masked with it and never reported, so typed words were dropped silently; it is reported as not read
    /// again ("Not read: under GA"), as the note reader's "PSH:" lines do (PatientNote, `previous`). (2) The history an
    /// operation implies ("Prior CABG", which answers the RCRI's ischemic heart disease and the ASA III example; "Prior
    /// TEVAR"; a prosthetic valve) was no longer filed, which the note reader still files from the same "PSH:" line. Each
    /// operation's own words are read for those history items only: never a second Past surgical history entry, a
    /// Previous cardiac surgery or a procedure (the entry above is the one entry; it links the cardiovascular page's
    /// Previous cardiac surgery through PastSurgeryNote.add). Conservative choice: the chip is offered, the user adds it.
    private static func readPastSurgery(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        var state = PastSurgeryNote.State(open: true, bodyEmpty: true)
        for op in PastSurgeryNote.read(s.text, state: &state, now: c.now, lenient: true).operations {
            s.mask(op.range)
            let entry = PastSurgeryNote.surgery(op.text, op.date)
            out.add(PatientNoteFinding(id: "psh:" + op.text.lowercased() + "|" + op.date.text, section: PatientNote.Part.history,
                                       label: "Past surgical history: " + entry.text, change: .pastSurgery(op.text, op.date)))
            if !op.aside.isEmpty, !out.asides.contains(where: { $0.caseInsensitiveCompare(op.aside) == .orderedSame }) {
                out.asides.append(op.aside)
            }
            guard !op.text.isEmpty else { continue }
            // Read as done ("s/p"): everything on this bar is a past operation, and the note reader files an aortic repair
            // only when it is told as past (PatientNote.repairPastBefore), as a "PSH:" line's date tells it.
            for f in PatientNote.read("s/p " + op.text, now: c.now, abbreviations: [:], choices: c.choices, askRoomAir: false).findings
                where impliedHistory(f.change) {
                route(f, op.text, c, &out)
            }
        }
    }

    /// The history items a past operation's own words file on the Past Surgical History bar ("Prior CABG", "Prior TEVAR", a
    /// prosthetic valve): readPastSurgery.
    static func impliedHistory(_ change: PatientNoteChange) -> Bool {
        switch change {
        case .problem, .prosthesis: return true
        default: return false
        }
    }

    private static func take(_ p: (range: NSRange, text: String), _ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        s.mask(p.range)
        // A bare Bentall asks which valve (1.8.1); the answer is read into the procedure.
        let asked = ProcedureCatalog.asking(p.text, choices: c.choices)
        for q in asked.questions where !out.questions.contains(where: { $0.id == q.id }) { out.questions.append(q) }
        let text = listedName(asked.text) ?? asked.text
        let items = PlannedProcedure.parse(text)
        let known = items.contains { $0.catalogID != nil }
        out.add(PatientNoteFinding(id: "procedure", section: PatientNote.Part.procedure, label: "Procedure: " + text, change: .procedure(text),
                                   note: known ? "Fills the risk-score inputs from the procedure list." : nil))
        if c.tab == .preop, rupturedAAA.first(p.text) != nil, let label = PatientCatalog.problem("aaa-ruptured")?.label {
            out.add(PatientNoteFinding(id: "problem:aaa-ruptured", section: PatientNote.Part.history, label: label, change: .problem("aaa-ruptured")))
        }
    }

    // MARK: The planned anesthetic

    static let planPrefix = "plan-anesthetic:"
    /// A technique written in shorthand ("under block", "ACB", "TIVA", "LMA"): the plan is the user's, not filled.
    static let techniqueWord = NoteRx(#"(?-i:\b(?:GA|GETA|MAC|ACB|TAP|ESP|PENG|QL|ISB|SCB|FNB|SAB|CSE|LMA|TIVA)\b)|\b(?:blocks?|regional|spinal|epidural|neuraxial|sedation|ipack)\b"#)
    static let planNote = "The usual plan for the procedure, as the Planned Procedure & Anesthetic box fills it."

    private static func isAnesthetic(_ f: PatientNoteFinding) -> Bool {
        if case .anesthetic = f.change { return true }
        return false
    }

    /// The planned anesthetic the Planned Procedure & Anesthetic box fills from procedures on the list, when the record has none and the
    /// line names no technique (even one the reader did not take, as in "TKA, spinal"). A plan already set is never
    /// replaced.
    private static func readPlan(_ line: String, _ c: QuickContext, _ out: inout QuickOut) {
        let techniques = [PatientNote.gaRx, PatientNote.neuraxialRx, PatientNote.macRx, PatientNote.regionalRx, techniqueWord]
        guard c.record.anesthetic.isEmpty, !out.findings.contains(where: isAnesthetic),
              !techniques.contains(where: { $0.first(line) != nil }),
              let p = out.findings.first(where: { $0.id == "procedure" }), case .procedure(let text) = p.change,
              PatientNote.status(p, in: c.record).canAdd else { return }
        let picked = PlannedProcedure.parse(text).compactMap { i in i.catalog.map { (procedure: $0, side: i.side) } }
        guard !picked.isEmpty else { return }
        let plan = ProcedureCatalog.risk(picked: picked).anesthetic
        for a in PatientCatalog.anesthetics where plan.contains(a.id) {
            out.add(PatientNoteFinding(id: planPrefix + a.id, section: PatientNote.Part.procedure, label: "Planned anesthetic: " + a.label.lowercased(),
                                       change: .anesthetic(a.id), note: planNote))
        }
    }

    // MARK: The intraoperative airway

    static let tubeRx = NoteRx(#"(?<![\d.])(?:(\d{1,2}(?:\.\d)?)\s*(?:mm\s*)?(?:cuffed\s+)?(?:ett|et tube|endotracheal tube)\b|\b(?:ett|et tube|endotracheal tube)\s*#?\s*(\d{1,2}(?:\.\d)?))(?![\d.])(?:\s*(?:@|at)?\s*(\d{2})(?:\s*cm\b|(?=\s*(?:$|[,;]|at\b|@))))?(?:\s*(?:at|@)?\s*(?:the\s+)?(lips?|teeth|incisors|gums|nares?)\b)?"#)
    static let dltRx = NoteRx(#"(?<![\w.])(?:(left|right|l|r)\s*)?(\d{2})\s*(?:fr|f)?\s*(?:(left|right|l|r)\s+)?(?:dlt|double[- ]lumen(?:\s+(?:tube|ett))?)\b"#)
    private static let airwayDevices: [(NoteRx, String)] = [
        (NoteRx(#"(?-i:\bVL\b)|\bvideo ?laryngoscop\w*|\bglide ?scope\b|\bglide\b|\bc-?mac\b|\bmcgrath\b"#), "Video laryngoscope"),
        (NoteRx(#"(?-i:\bDL\b)|\bdirect laryngoscop\w*|\b(?:mac|macintosh)\s*#?\s*[1-5]\b|\bmiller\s*#?\s*[0-4]\b"#), "Direct laryngoscope"),
        (NoteRx(#"\b(?:fob|foi|afoi)\b|\bfib(?:er|re) ?optic\w*|\bflexible (?:scope|bronchoscop\w*)"#), "Fiberoptic scope"),
        (NoteRx(#"\b(?:lma|i-?gel|sga)\b|\bsupraglottic\b|\blaryngeal mask\b"#), "Supraglottic airway"),
    ]
    /// "LMA 4", "LMA #4", "i-gel size 4", "#4 LMA", "size 4 i-gel". Groups: 1 the device before a size (2), or a size (3)
    /// before the device (4).
    static let lmaRx = NoteRx(#"\b(lma|i-?gel|laryngeal mask(?: airway)?)\s*(?:#|size)?\s*([1-6](?:\.5)?)(?![\d.]|\s*(?:mm|cm|ml|mg|%|fr)\b)|(?<![\w.])(?:#|size\s*)?([1-6](?:\.5)?)\s+(lma|i-?gel)\b"#)
    private static let gradeRx = NoteRx(#"\b(?:grade|gr\.?|cl|c/l|cormack(?:[- ]lehane)?)\s*:?\s*(2a|2b|3a|3b|iv|iii|ii|i|[1-4])\b"#)
    /// A score's grade, never the airway's ("Mallampati 3", "ASA 3").
    private static let scoreBefore = NoteRx(#"\b(?:mallampati|mp|asa|nyha|ckd|ulbt)\s*$"#)
    /// A laryngoscope right after a grade ("gr 3 DL", "grade 2a with VL"), and one named later in its piece.
    private static let laryngoscopeAfter = NoteRx(#"^[\s(\[]*(?:(?:on|with|via|by)\s+|w/\s*)?[\s(\[]*(?:(?-i:DL|VL)\b|mac\s*#?\s*[1-5]\b|miller\b|glide\s*scope|glidescope|glide\b|c-?mac\b|mcgrath\b|(?:video|direct)\s*laryngoscop\w*|laryngoscop\w*)"#)
    private static let laryngoscopeWord = NoteRx(#"(?-i:\b(?:DL|VL)\b)|\b(?:mac\s*#?\s*[1-5]|miller|glide\s*scope|glidescope|glide|c-?mac|mcgrath|(?:video|direct)\s*laryngoscop\w*|laryngoscop\w*)\b"#)
    private static let gradeNotBefore = NoteRx(#"\b(?:mask|mv|bmv|han|mallampati|mp|asa|nyha|ckd|ulbt|ventilation)\s*$"#)
    private static let airwayContext = NoteRx(#"(?-i:\b(?:VL|DL)\b)|\b(?:ett|et tube|endotracheal|intubat\w*|laryngoscop\w*|glide ?scope|glide|c-?mac|mcgrath|miller|mac\s*#?\s*[1-5]|view|cormack|lma|i-?gel|dlt|bougie|fob)\b"#)
    private static let maskGradeRx = NoteRx(#"\b(?:(?:bag[- ])?mask|mv|bmv)(?:\s+ventilation)?\s+(?:grade|gr\.?)\s*:?\s*([1-4])\b|\bhan\s*(?:grade)?\s*:?\s*([1-4])\b|\b(?:grade|gr\.?)\s*:?\s*([1-4])\s+(?:bag[- ])?(?:mask|mv|bmv)\b"#)
    /// After a grade: the mask, not the laryngoscopy ("grade 1 mask").
    private static let gradeNotAfter = NoteRx(#"^\s*(?:bag[- ])?(?:mask|mv|bmv|ventilation)\b"#)
    /// A device that was there but not used, said right next to it: "VL in room", "glidescope available", "backup LMA",
    /// "DL grade 1 with VL backup" (the VL).
    private static let standbyAfter = NoteRx(#"^\s*(?:(?:is|was|as|on)\s+)?(?:in (?:the )?room|available|avail|backup|back-?up|back up|standby|on standby|ready|at (?:the )?bedside|on hand|if needed|prn)\b"#)
    private static let standbyBefore = NoteRx(#"\b(?:backup|back-?up|back up|standby|available|spare)\s*:?\s*$"#)
    /// "view" right after a grade, and where a phrase ends.
    private static let viewAfter = NoteRx(#"^\s*view\b"#)
    private static let phraseEnd = NoteRx(#"\.(?:\s|$)|;|/"#)
    /// The mask named in a phrase, for a grade after it.
    private static let maskCue = NoteRx(#"\b(?:(?:bag[- ])?mask(?:ing)?|mv|bmv|ventilation)\b"#)
    /// The questions when two laryngoscopies are named, or one with two grades; the answer is kept in `choices` under the
    /// id, with the value it was given for.
    static let laryngoscopyQuestion = "quick:laryngoscopy"
    static let gradeQuestion = "quick:grade"
    /// A view grade 2 written without a or b.
    static let grade2Question = "quick:grade2"
    /// A grade only a mask phrase points to, in a line that names a laryngoscope and no other grade: mask or view?
    static let gradeKindQuestion = "quick:gradekind"
    static let gradeKindMask = "gradekind-mask"
    static let gradeKindView = "gradekind-view"
    private static let maskEaseRx = NoteRx(#"\b(easy|difficult|diff)\s+(?:(?:bag[- ])?mask(?:ing)?|mv|bmv)(?:\s+ventilation)?\b|\b(?:(?:bag[- ])?mask(?:ing)?|mv|bmv)(?:\s+ventilation)?\s+(?:was\s+)?(easy|difficult|diff)\b"#)
    private static let intubationEaseRx = NoteRx(#"\b(easy|difficult|diff)\s+(?:intubation|(?-i:DL|VL)|laryngoscopy)\b|\bintubation\s+(?:was\s+)?(easy|difficult)\b"#)
    private static let attemptsRx = NoteRx(#"(?<![\w])(?:[x×]\s?([1-9])\s+attempts?|([1-9])\s+attempts?|(first|1st)[- ](?:attempt|pass)|(second|2nd)[- ]attempt|(third|3rd)[- ]attempt)\b"#)
    static let inductionTiming = NoteRx(#"\b(?:pre|post)-?\s?induction\b|\b(?:before|after)\s+induction\b"#)
    /// The other timing words that make a device list planned on the Preoperative tab; on the Intraoperative tab they
    /// say when it went in. Masked only for the note reader, after blood is read ("2 PRBC in the OR" is still asked).
    static let placedTiming = NoteRx(#"\b(?:before|after)\s+intubation\b|\bin the or\b|\bonce asleep\b"#)

    /// The airway fields the bar fills, as PatientRecord.intraopAirway names them.
    static let airwayFields = ["device", "grade", "maskGrade", "mask", "intubation", "attempts", "tube"]

    private static func readAirway(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        var found: [(key: String, value: String, label: String)] = []
        var ranges: [NSRange] = []
        func put(_ key: String, _ value: String, _ label: String, _ r: NSRange, certain: Bool = false) {
            guard !found.contains(where: { $0.key == key }) else { return }
            found.append((key, value, label))
            ranges.append(r)
            if certain { s.certain.append(r) }
        }
        func negated(_ r: NSRange, _ text: String) -> Bool { pieceNegation.first(around(r, in: text).before) != nil }
        var text = s.text

        // The tube: "7.5 ETT 23 cm", "ETT 8.0 @ 22 at the teeth", "37 Fr L DLT".
        if let m = tubeRx.first(text), let size = group(m, 1, text) ?? group(m, 2, text), let v = num(size),
           (2...10).contains(v), (v * 2).rounded() == v * 2, !negated(m.range, text) {
            let ett = (text as NSString).range(of: "ett", options: .caseInsensitive, range: m.range)
            if ett.location == NSNotFound || c.means("ett-tube", at: ett) {
                var tube = NumText.short(v, places: 1)
                if v == v.rounded() { tube += ".0" }
                tube += " ETT"
                if let d = number(m, 3, text), (8...35).contains(d) {
                    tube += ", " + NumText.short(d) + " cm"
                    if let at = group(m, 4, text)?.lowercased() {
                        let place = at.hasPrefix("lip") ? "lip" : (at.hasPrefix("gum") ? "gums" : (at.hasPrefix("nare") ? "nare" : "teeth"))
                        tube += " at the " + place
                    }
                }
                put("tube", tube, tube, m.range, certain: true)
            }
        } else if let m = dltRx.first(text), let v = number(m, 2, text), (26...41).contains(v), !negated(m.range, text) {
            let side = (group(m, 1, text) ?? group(m, 3, text))?.lowercased()
            let word = side.map { $0.hasPrefix("l") ? " left" : " right" } ?? ""
            let tube = NumText.short(v) + " Fr" + word + " DLT"
            put("tube", tube, tube, m.range, certain: true)
        } else if let m = lmaRx.first(text), let size = group(m, 2, text) ?? group(m, 3, text), let v = num(size), (1...6).contains(v),
                  (v * 2).rounded() == v * 2, !negated(m.range, text),
                  standbyAfter.first((text as NSString).substring(from: m.range.location + m.range.length)) == nil,
                  standbyBefore.first((text as NSString).substring(to: m.range.location)) == nil {
            // A supraglottic airway's size (1.8.1), in the Tube field as written ("LMA 4", "i-gel 4"); the device is read
            // below. The word is not masked here, so the device still is.
            let word = (group(m, 1, text) ?? group(m, 4, text) ?? "LMA").lowercased()
            let name = word.hasPrefix("i") ? "i-gel" : "LMA"
            let tube = name + " " + NumText.short(v)
            let sizeRange = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 3)
            put("tube", tube, tube, sizeRange, certain: true)
        }
        // The mask grade: "mask grade 2", "Han 2", "grade 1 mask", or a grade whose phrase names the mask before it with
        // no laryngoscopy between ("easy mask (grade 1)", "mask: grade 1", "Mask ventilation: grade 1").
        text = s.text
        let whole = NSRange(location: 0, length: (text as NSString).length)
        var maskGrade: (value: String, range: NSRange)?
        // A laryngoscope right after the grade makes it the view grade ("easy mask gr 3 DL").
        func scopeNext(_ r: NSRange) -> Bool {
            laryngoscopeAfter.first((text as NSString).substring(from: r.location + r.length)) != nil
        }
        if let m = maskGradeRx.first(text), let g = group(m, 1, text) ?? group(m, 2, text) ?? group(m, 3, text), !negated(m.range, text),
           !scopeNext(m.range) {
            maskGrade = (g, m.range)
        }
        func maskPhrase(_ text: String) -> Bool {
            // The phrase ends at a full stop, a semicolon or a slash ("Easy mask. Grade 3 view", "easy BMV/grade 3").
            let before = phraseEnd.all(text).last.map { (text as NSString).substring(from: $0.range.location + $0.range.length) } ?? text
            guard let mask = maskCue.all(before).last else { return false }
            guard let scope = airwayContext.all(before).last else { return true }
            return scope.range.location < mask.range.location
        }
        let context = airwayContext.first(text) != nil
        let grades = ["1": "1", "i": "1", "2a": "2a", "2b": "2b", "3": "3", "3a": "3", "3b": "3", "iii": "3", "4": "4", "iv": "4"]
        // The view grades, each with its range (nil for a bare "2", which needs 2a or 2b).
        var views: [(value: String?, range: NSRange)] = []
        let allGrades = gradeRx.all(text).filter { m in maskGrade.map { NSIntersectionRange($0.range, m.range).length == 0 } ?? true }
        for m in allGrades {
            guard let g = group(m, 1, text)?.lowercased() else { continue }
            let p = around(m.range, in: text)
            guard scoreBefore.first(p.before) == nil else { continue }
            // "Grade 3 view" and "gr 3 DL" are the view, whatever came before them.
            let view = viewAfter.first(p.after) != nil || scopeNext(m.range)
            if !view {
                guard gradeNotBefore.first(p.before) == nil else { continue }
                if gradeNotAfter.first(p.after) != nil || maskPhrase(p.before) {
                    guard maskGrade == nil, ["1", "2", "3", "4"].contains(g), !negated(m.range, text) else {
                        s.mask(m.range)
                        continue
                    }
                    // Only the phrase says mask, a laryngoscope follows later in the piece, and the line gives no other
                    // grade ("easy mask (grade 3) DL"): mask or view? Asked, filed once chosen.
                    if gradeNotAfter.first(p.after) == nil, laryngoscopeWord.first(p.after) != nil, allGrades.count == 1 {
                        let asked = PatientNote.question(gradeKindQuestion, "Grade " + g, value: g,
                                                         options: [AbbreviationMeaning("mask", id: gradeKindMask), AbbreviationMeaning("view", id: gradeKindView)],
                                                         usual: gradeKindView, c.choices)
                        out.questions.append(asked.question)
                        if asked.answer == gradeKindMask {
                            maskGrade = (g, m.range)
                        } else if asked.answer == gradeKindView {
                            views.append((value: grades[g], range: m.range))
                        } else {
                            s.mask(m.range)
                        }
                        continue
                    }
                    maskGrade = (g, m.range)
                    continue
                }
            }
            // "grade 1 view": the word "view" goes with the grade, so it is not left as unread text (1.8.1).
            var gr = m.range
            if let va = viewAfter.first(p.after) { gr.length += va.range.location + va.range.length }
            if context { views.append((value: grades[g], range: gr)) }
        }
        // 1.10 (Ben, Nov 7): the Han mask grade is retired. It is still read, so it is not filed as the view grade, and is
        // then left out: nothing is recorded for it.
        if let mg = maskGrade { s.mask(mg.range) }
        // Laryngoscopes in the order written; one said to be in the room, available or a backup was not used.
        var scopes: [(device: String, range: NSRange, certain: Bool)] = []
        for (rx, device) in airwayDevices {
            for m in rx.all(text) {
                let t = (text as NSString).substring(with: m.range).lowercased()
                if t.hasPrefix("mac"), !c.means("mac-blade", at: m.range) { continue }
                let after = (text as NSString).substring(from: m.range.location + m.range.length)
                if standbyAfter.first(after) != nil || standbyBefore.first((text as NSString).substring(to: m.range.location)) != nil { continue }
                scopes.append((device: device, range: m.range, certain: device == "Direct laryngoscope" && t.hasPrefix("mac")))
            }
        }
        scopes.sort { $0.range.location < $1.range.location }
        // A blade named with a video laryngoscope ("Glidescope Mac 3", "C-MAC 3", "VL with Miller 2") is that
        // laryngoscope's blade, not a second, direct laryngoscopy (1.8.1). The blade has no field: it is not filed.
        let videos = scopes.filter { $0.device == "Video laryngoscope" }.map(\.range)
        scopes.removeAll { sc in
            let t = (text as NSString).substring(with: sc.range).lowercased()
            guard sc.device == "Direct laryngoscope", t.hasPrefix("mac") || t.hasPrefix("miller") else { return false }
            let blade = videos.contains { v in
                if NSIntersectionRange(v, sc.range).length > 0 { return true }
                let a = v.location < sc.range.location ? v.location + v.length : sc.range.location + sc.range.length
                let b = v.location < sc.range.location ? sc.range.location : v.location
                guard b >= a else { return false }
                let gap = (text as NSString).substring(with: NSRange(location: a, length: b - a)).lowercased()
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-(),")))
                return gap.isEmpty || gap == "with" || gap == "w/" || gap == "blade"
            }
            if blade {
                ranges.append(sc.range)
                s.certain.append(sc.range)
            }
            return blade
        }
        func grade(in span: NSRange) -> (value: String?, range: NSRange)? { views.first { NSLocationInRange($0.range.location, span) } }
        func file(_ g: (value: String?, range: NSRange)) {
            if let v = g.value {
                put("grade", v, "View grade " + v, g.range)
            } else {
                // A grade 2 with no a or b ("Cormack-Lehane 2"): asked, filed once chosen (1.8.1).
                s.mask(g.range)
                let asked = PatientNote.question(grade2Question, "View grade 2", value: "2",
                                                 options: [AbbreviationMeaning("2a", id: "grade-2a"), AbbreviationMeaning("2b", id: "grade-2b")],
                                                 usual: "", c.choices)
                out.questions.append(asked.question)
                if let answer = asked.answer, answer.hasPrefix("grade-2") {
                    put("grade", String(answer.dropFirst(6)), "View grade " + answer.dropFirst(6), NSRange(location: NSNotFound, length: 0))
                }
            }
        }
        let none = NSRange(location: NSNotFound, length: 0)
        let short = ["Video laryngoscope": "VL", "Direct laryngoscope": "DL", "Fiberoptic scope": "Fiberoptic scope", "Supraglottic airway": "SGA"]
        var devices: [String] = []
        for sc in scopes where !devices.contains(sc.device) { devices.append(sc.device) }
        if devices.count > 1 {
            // Two laryngoscopies ("DL grade 3, VL grade 1"): each grade goes with its own device, and the user chooses
            // which one goes in; nothing is filed until then.
            var pairs: [(device: String, grade: String?)] = []
            for (i, sc) in scopes.enumerated() {
                let end = i + 1 < scopes.count ? scopes[i + 1].range.location : whole.length
                let g = grade(in: NSRange(location: sc.range.location, length: end - sc.range.location))
                if let g { s.mask(g.range) }
                if let g, g.value == nil { out.skip("View grade 2 · choose 2a or 2b in the airway course") }
                s.mask(sc.range)
                if !pairs.contains(where: { $0.device == sc.device }) { pairs.append((device: sc.device, grade: g?.value)) }
            }
            for v in views { s.mask(v.range) }
            if !c.record.arrivesWithAirway {
                let options = pairs.enumerated().map { i, pair in
                    AbbreviationMeaning((short[pair.device] ?? pair.device) + (pair.grade.map { ", grade " + $0 } ?? ""), id: "laryngoscopy-" + String(i))
                }
                let asked = PatientNote.question(laryngoscopyQuestion, "Laryngoscopy", value: options.map(\.text).joined(separator: " | "),
                                                 options: options, usual: options.last?.id ?? "", c.choices)
                out.questions.append(asked.question)
                if let answer = asked.answer, let i = options.firstIndex(where: { $0.id == answer }) {
                    put("device", pairs[i].device, pairs[i].device, none)
                    if let g = pairs[i].grade { put("grade", g, "View grade " + g, none) }
                }
            }
        } else {
            if let first = scopes.first {
                put("device", first.device, first.device, first.range, certain: first.certain)
                for sc in scopes.dropFirst() { s.mask(sc.range) }
            }
            // One laryngoscopy with two view grades ("DL grade 1, grade 3"): asked, nothing filed until then.
            var values: [String] = []
            for v in views { if let x = v.value, !values.contains(x) { values.append(x) } }
            if values.count > 1 {
                for v in views { s.mask(v.range) }
                if !c.record.arrivesWithAirway {
                    let options = values.map { AbbreviationMeaning("grade " + $0, id: "grade-" + $0) }
                    let asked = PatientNote.question(gradeQuestion, "View grade", value: values.joined(separator: ","), options: options,
                                                     usual: options.last?.id ?? "", c.choices)
                    out.questions.append(asked.question)
                    if let answer = asked.answer, let v = values.first(where: { "grade-" + $0 == answer }) { put("grade", v, "View grade " + v, none) }
                }
            } else if let g = views.first(where: { $0.value != nil }) ?? views.first {
                file(g)
                for v in views where v.range.location != g.range.location { s.mask(v.range) }
            }
        }
        // A Han grade of 3 (difficult mask ventilation) or 4 (unable to mask ventilate): the grade itself is retired, but
        // what it says is kept as a difficult mask with the grade in its note, as a saved grade is read
        // (PatientAirway.migratedMask), so it is not dropped from the course and the handoff (Han R, et al. Grading scale
        // for mask ventilation. Anesthesiology 2004;101:267). Conservative choice: an "easy" written beside it ("easy mask,
        // Han 4") is read as the difficult mask the grade says, as a saved easy with a grade of 4 is. Grades 1-2 add nothing.
        let han = maskGrade.flatMap { Int($0.value) }.flatMap { $0 >= 3 ? $0 : nil }
        if let m = maskEaseRx.first(text), let w = (group(m, 1, text) ?? group(m, 2, text))?.lowercased(), !negated(m.range, text) {
            let v = w == "easy" ? "easy" : "difficult"
            if han == nil { put("mask", v, "Mask " + v, m.range) } else { s.mask(m.range) }
        }
        if let mg = maskGrade, let g = han { put("maskGrade", String(g), "Mask difficult: " + PatientAirway.hanNote(g), mg.range) }
        if let m = intubationEaseRx.first(text), let w = (group(m, 1, text) ?? group(m, 2, text))?.lowercased(), !negated(m.range, text) {
            let v = w == "easy" ? "easy" : "difficult"
            put("intubation", v, "Intubation " + v, m.range)
        }
        // Attempts: the highest ordinal ("1st attempt DL failed, 2nd attempt VL" is 2); counts with each of two
        // laryngoscopes add up ("DL 1 attempt failed, VL 1 attempt success" is 2).
        let ordinals = ["first": 1, "1st": 1, "second": 2, "2nd": 2, "third": 3, "3rd": 3]
        var highest = 0
        var perDevice: [String: Int] = [:]
        var attemptRanges: [NSRange] = []
        for m in attemptsRx.all(text) {
            attemptRanges.append(m.range)
            if let n = (group(m, 1, text) ?? group(m, 2, text)).flatMap({ Int($0) }) {
                let piece = pieceRange(m.range, in: text)
                if let sc = scopes.first(where: { NSLocationInRange($0.range.location, piece) }) {
                    perDevice[sc.device] = Swift.max(perDevice[sc.device] ?? 0, n)
                } else {
                    highest = Swift.max(highest, n)
                }
            } else if let n = (group(m, 3, text) ?? group(m, 4, text) ?? group(m, 5, text)).flatMap({ ordinals[$0.lowercased()] }) {
                highest = Swift.max(highest, n)
            }
        }
        let counted = Swift.max(highest, perDevice.values.reduce(0, +))
        if counted > 0, let r = attemptRanges.first {
            let n = counted
            put("attempts", String(n), n == 1 ? "1 attempt" : "\(n) attempts", r)
            for x in attemptRanges.dropFirst() { s.mask(x) }
        }
        for r in ranges { s.mask(r) }
        guard !found.isEmpty else { return }
        if c.record.arrivesWithAirway { return out.skip("Airway course · the patient arrives with an airway (Preop tab)") }
        for f in found {
            out.add(PatientNoteFinding(id: "intraop-airway:" + f.key, section: intraop, label: f.label, change: .intraopAirway(f.key, f.value)))
        }
    }

    // MARK: 1.11 — what still forced a page (P1-12)
    //
    // Six rules for what a clinician says in the cardiac workup and at the ends of the case, each filed only from what
    // the line states: ECG findings behind an ECG cue, the airway at handoff and the disposition, the two No answers of
    // the Cardiopulmonary Evaluation, the stress test, and intraoperative events. Each masks what it read, so the note
    // reader does not read the same words as history ("sinus tachycardia" on an ECG is not the symptom), and a word
    // negated within its comma piece ("no Q waves", "not extubated") is never filed as said.

    // MARK: ECG findings

    /// The cue a line needs before its rhythm and conduction words are ECG findings: "AF" alone stays history, and
    /// "sinus surgery" files nothing.
    static let ecgCue = NoteRx(#"\b(?:ecg|ekg|12[- ]lead|(?-i:NSR)|(?:normal\s+)?sinus\s+(?:rhythm|brady\w*|tach\w*)|(?-i:[LR]BBB)|bundle[- ]branch|paced(?:\s+rhythm)?|[av]v?[- ]paced|(?:atrial|ventricular|dual)[- ]?paced|q[- ]waves?)\b"#)
    /// "normal ECG", "ECG unremarkable": sinus rhythm, said as a whole.
    static let ecgNormal = NoteRx(#"\b(?:normal|unremarkable|(?-i:WNL))\s+(?:12[- ]lead\s+)?(?:ecg|ekg)\b|\b(?:ecg|ekg)\b\s*(?:[:=-]\s*)?(?:is\s+|was\s+)?(?:normal|unremarkable|(?-i:WNL))\b"#)

    private struct ECGRule {
        let rx: NoteRx
        let finding: String
        /// Skipped when the text just before the mention matches ("incomplete RBBB" is not the block).
        let notBefore: NoteRx?
        init(_ p: String, _ finding: String, notBefore: String? = nil) {
            rx = NoteRx(p)
            self.finding = finding
            self.notBefore = notBefore.map { NoteRx($0) }
        }
    }
    private static let incompleteBefore = #"\bincomplete\s+$"#
    /// "pilonidal sinus", "coronary sinus", "endoscopic sinus surgery": anatomy, not the rhythm.
    private static let anatomyBefore = #"\b(?:pilonidal|maxillary|frontal|ethmoid\w*|sphenoid\w*|paranasal|coronary|carotid|sagittal|cavernous|venous|transverse|sigmoid|urogenital|dermal|endoscopic)\s+$"#
    /// Words that mean something else away from the ECG ("DDD" the disc disease, "RAD" the airway disease, "LVH" on
    /// an echo, a bare "sinus"): findings only in the ECG's own run of comma pieces.
    private static let ecgAmbiguous: Set<String> = ["sinus", "ddd", "aai", "vvi", "rad", "lvh", "rvh"]
    /// What an ECG piece may hold besides findings ("with", "rate 72", "occasional").
    private static let ecgFiller = NoteRx(#"\b(?:with|and|w|no|new|old|occasional|frequent|rare|borderline|possible|probable|mild|rate|hr|bpm|at|\d+)\b|\W+"#)
    /// "echo LVH", "LVH on echo": the echo's finding, not the ECG's.
    private static let echoBefore = NoteRx(#"\b(?:echo\w*|tte|tee)\b"#)
    private static let echoAfter = NoteRx(#"^\s*(?:on|by|per|in)\s+(?:the\s+)?(?:echo\w*|tte|tee)\b"#)
    /// PatientECG.findings by the words an ECG line uses, in reading order: the paced rhythms before the bare "paced",
    /// so "A-paced" is not also ventricular pacing. "LAD" is left out (the artery); "left axis deviation" is written out.
    private static let ecgRules: [ECGRule] = [
        ECGRule(#"\bsinus\s+brady(?:cardia|cardic)?\b"#, "Sinus bradycardia"),
        ECGRule(#"\bsinus\s+tach(?:y|ycardia|ycardic)?\b"#, "Sinus tachycardia"),
        // A bare "sinus" is sinus rhythm only behind the cue ("EKG: sinus, Q waves"), and never the sinus of a surgery,
        // a node, a pause or the aorta.
        ECGRule(#"\bnormal\s+sinus(?:\s+rhythm)?\b|(?-i:\bNSR\b)|\bsinus\s+rhythm\b|\bregular\s+sinus\b|\bsinus\b(?=\s*(?:[,;.:)]|$|(?:with|and|&|\+)\b))"#, PatientECG.nsr, notBefore: anatomyBefore),
        ECGRule(#"\batrial\s+fibrillation\b|\ba[-. ]?fib\b|(?-i:\b(?:AF|PAF)\b)"#, "Atrial fibrillation"),
        ECGRule(#"\batrial\s+flutter\b|\ba[-. ]?flutter\b|(?-i:\bAFL\b)"#, "Atrial flutter"),
        ECGRule(#"(?-i:\bSVT\b)|\bsupraventricular\s+tachycardia\b"#, "SVT"),
        ECGRule(#"\b(?:atrial|(?-i:A))[- ]?paced\b|(?-i:\bAAI\b)(?:[- ]paced\b)?"#, "Paced rhythm (atrial)"),
        ECGRule(#"\b(?:dual(?:[- ]chamber)?|(?-i:AV))[- ]?paced\b|(?-i:\bDDD\b)(?:[- ]paced\b)?"#, "Paced rhythm (AV)"),
        ECGRule(#"\b(?:ventricular|(?-i:V))[- ]?paced\b|(?-i:\bVVI\b)(?:[- ]paced\b)?|\bpaced(?:\s+rhythm)?\b"#, "Paced rhythm (ventricular)"),
        ECGRule(#"\b(?:first|1st)[- ]degree\s+(?:av\s+|heart\s+)?block\b|\b1°\s*(?:av\s*)?(?:b|block)\b|(?-i:\b1(?:st)?\s*AVB\b)"#, "First-degree AV block"),
        ECGRule(#"\bmobitz\s+(?:i|1|type\s+(?:i|1))\b(?!i)|\bwenckebach\b|\b(?:second|2nd)[- ]degree(?:\s+av)?(?:\s+block)?,?\s+type\s+(?:i|1)\b(?!i)"#, "Mobitz I (Wenckebach)"),
        ECGRule(#"\bmobitz\s+(?:ii|2|type\s+(?:ii|2))\b|\b(?:second|2nd)[- ]degree(?:\s+av)?(?:\s+block)?,?\s+type\s+(?:ii|2)\b"#, "Mobitz II"),
        ECGRule(#"\bcomplete\s+heart\s+block\b|\b(?:third|3rd)[- ]degree\s+(?:av\s+|heart\s+)?block\b|(?-i:\bCHB\b)"#, "Complete heart block"),
        ECGRule(#"(?-i:\bRBBB\b)|\bright\s+bundle(?:[- ]branch)?(?:\s+block)?\b"#, "Right bundle branch block", notBefore: incompleteBefore),
        ECGRule(#"(?-i:\bLBBB\b)|\bleft\s+bundle(?:[- ]branch)?(?:\s+block)?\b"#, "Left bundle branch block", notBefore: incompleteBefore),
        ECGRule(#"(?-i:\bLAFB\b|\bLAHB\b)|\bleft\s+anterior\s+(?:fascicular|hemi)[- ]?block\b"#, "Left anterior fascicular block"),
        ECGRule(#"\bbifascicular(?:\s+block)?\b"#, "Bifascicular block"),
        ECGRule(#"(?-i:\bLVH\b)|\bleft\s+ventricular\s+hypertrophy\b"#, "Left ventricular hypertrophy"),
        ECGRule(#"(?-i:\bRVH\b)|\bright\s+ventricular\s+hypertrophy\b"#, "Right ventricular hypertrophy"),
        ECGRule(#"\b(?:pathologic(?:al)?\s+)?q[- ]waves?\b"#, "Q waves (old infarct)"),
        ECGRule(#"\bst[- ]?(?:segment\s+)?depressions?\b|\bst\s+dep\b"#, "ST depression"),
        ECGRule(#"\bst[- ]?(?:segment\s+)?elevations?\b|(?-i:\bSTE\b)"#, "ST elevation"),
        ECGRule(#"\bt[- ]wave\s+inversions?\b|\binverted\s+t[- ]waves?\b|(?-i:\bTWI\b)"#, "T-wave inversion"),
        ECGRule(#"\b(?:prolonged|long)\s+qtc?\b|\bqtc?\s+prolongation\b"#, "Prolonged QTc"),
        ECGRule(#"\bshort\s+pr\b|\bpre-?excitation\b|\bdelta\s+waves?\b|(?-i:\bWPW\b)|\bwolff"#, "Short PR (pre-excitation)"),
        // 1.12 follow-up (Ben, Nov 12): in any letter case, as the history reader reads them ("pvcs" under an ECG cue).
        ECGRule(#"\bPVCs?\b|\bpremature\s+ventricular\b"#, "PVCs"),
        ECGRule(#"(?-i:\bPACs\b)|\bpremature\s+atrial\b"#, "PACs"),
        ECGRule(#"\bnon-?specific\s+(?:st(?:[- ]t)?|t[- ]wave)(?:\s+wave)?\s+changes\b|(?-i:\bNSSTTW\b)|\bst[- ]t\s+(?:wave\s+)?changes\b"#, "Nonspecific ST-T changes"),
        ECGRule(#"\blow\s+voltage\b"#, "Low voltage"),
        ECGRule(#"\bright\s+axis(?:\s+deviation)?\b|(?-i:\bRAD\b)"#, "Right axis deviation"),
        ECGRule(#"\bleft\s+axis(?:\s+deviation)?\b"#, "Left axis deviation"),
    ]

    /// The ECG itself named in a piece ("ECG: AF", "EKG shows SVT"), which the rhythms the history reader also reads need.
    private static let ecgWord = NoteRx(#"\b(?:ecg|ekg|12[- ]lead|tracing|rhythm\s+strip)\b"#)
    /// Findings the history reader reads as problems too (PatientECGLink.establishes): atrial fibrillation and flutter,
    /// SVT and the high-grade blocks. Paced rhythms are not among them: "V-paced" is only ever the rhythm.
    private static let ecgHistoryWords: Set<String> = ["Atrial fibrillation", "Atrial flutter", "SVT", "Mobitz II", "Complete heart block"]

    /// A word negated within its comma piece and its sentence ("no Q waves", "without bronchospasm"): the one-liner's
    /// negation, so neither "no complications, extubated" nor "No CP. ECG NSR" negates what follows.
    private static func pieceNegated(_ r: NSRange, in text: String) -> Bool { pieceNegation.first(sameSentence(around(r, in: text).before)) != nil }

    /// The comma pieces the ECG is told in: the piece with the cue, then the pieces after it for as long as they hold
    /// only findings ("EKG: NSR, rate 72, LVH"); "RAD on albuterol" or "echo LVH" ends the run.
    private static func ecgRun(_ text: String) -> [NSRange] {
        let ns = text as NSString
        var out: [NSRange] = []
        var a = 0
        var inRun = false
        var bounds: [Int] = []
        for i in 0..<ns.length where ns.character(at: i) == 44 || ns.character(at: i) == 59 { bounds.append(i) }
        bounds.append(ns.length)
        for b in bounds {
            let r = NSRange(location: a, length: b - a)
            let p = ns.substring(with: r)
            if ecgCue.first(p) != nil {
                inRun = true
                out.append(r)
            } else if inRun {
                var left = spaced(ecgNormal, p)
                for rule in ecgRules { left = spaced(rule.rx, left) }
                left = spaced(ecgFiller, left)
                if left.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(r) } else { inRun = false }
            }
            a = b + 1
        }
        return out
    }
    /// The text after the last word that names the ECG ("denies chest pain ECG NSR": what follows "ECG").
    private static func afterECGWord(_ before: String) -> String {
        guard let last = ecgWord.all(before).last else { return before }
        return (before as NSString).substring(from: last.range.location + last.range.length)
    }
    /// A finding negated after the ECG is named, in its own sentence ("ECG: no Q waves"); a "no" or "denies" said of
    /// the history before the ECG is not the finding's.
    private static func ecgNegated(_ r: NSRange, in text: String) -> Bool {
        pieceNegation.first(afterECGWord(sameSentence(around(r, in: text).before))) != nil
    }
    private static func ecgSaidOfEcho(_ r: NSRange, in text: String) -> Bool {
        let p = around(r, in: text)
        return echoBefore.first(afterECGWord(p.before)) != nil || echoAfter.first(p.after) != nil
    }

    private static func readECG(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        var text = s.text
        guard ecgCue.first(text) != nil else { return }
        let run = ecgRun(text)
        var ranges: [NSRange] = []
        var findings: [(finding: String, note: String?)] = []
        func take(_ r: NSRange, _ finding: String, note: String? = nil) {
            ranges.append(r)
            if !findings.contains(where: { $0.finding == finding }) { findings.append((finding, note)) }
            text = (text as NSString).replacingCharacters(in: r, with: String(repeating: " ", count: r.length))
        }
        if let m = ecgNormal.first(text), !ecgNegated(m.range, in: text) { take(m.range, PatientECG.nsr, note: "From a normal ECG.") }
        for rule in ecgRules {
            for m in rule.rx.all(text) {
                if let nb = rule.notBefore, nb.first((text as NSString).substring(to: m.range.location)) != nil { continue }
                // A rhythm the history reader also reads ("AF on apixaban, ECG: NSR") is the ECG's only in the ECG's own
                // comma piece; anywhere else in the line it stays history.
                if ecgHistoryWords.contains(rule.finding), ecgWord.first((text as NSString).substring(with: pieceRange(m.range, in: text))) == nil { continue }
                // "DDD", "RAD", "LVH" and a bare "sinus" are the ECG's only where the ECG is being told.
                let said = (text as NSString).substring(with: m.range).lowercased()
                if ecgAmbiguous.contains(said), !run.contains(where: { NSLocationInRange(m.range.location, $0) }) { continue }
                if rule.finding.hasSuffix("ventricular hypertrophy"), ecgSaidOfEcho(m.range, in: text) { continue }
                if ecgNegated(m.range, in: text) {
                    ranges.append(m.range)
                    continue
                }
                take(m.range, rule.finding)
                break
            }
        }
        guard !ranges.isEmpty else { return }
        // The cue words themselves ("ECG:", "12-lead") are not history either.
        for m in ecgCue.all(text) { ranges.append(m.range) }
        for r in ranges { s.mask(r) }
        for f in findings {
            var note = f.note
            if let e = PatientECGLink.establishes[f.finding], let p = PatientCatalog.problem(e.problem) {
                note = (note.map { $0 + " " } ?? "") + "Also files " + p.label + " in the history, as the ECG page does."
            }
            route(PatientNoteFinding(id: "ecg:" + f.finding, section: PatientNote.Part.assessment, label: "ECG: " + f.finding, change: .ecg(f.finding), note: note),
                  s.original, c, &out)
        }
    }

    // MARK: The cardiopulmonary tests (1.12 follow-up, Ben, Nov 18)

    /// "TTE 6/26 EF 35%, mod MR, RV nl", "LHC: LAD 90%, RCA 40%", "RHC: PCWP 18", "PFT FEV1 62%", "CXR: small L effusion", "carotid US: R ICA
    /// 70-99%", "radial US: R radial 2.6 mm": each finding is read only inside its study's run (CardioText), as chips to confirm; what is read
    /// is masked, so the history reader does not read the same words again.
    private static func readCardio(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut, page: CardioStudy?) {
        let reading = CardioText.read(s.text, page: page, now: c.now)
        // A study that was not done ("no echo", "needs TTE") reads nothing and its words are masked, as the stress test's are.
        for r in reading.masks {
            s.mask(r)
            // What was read for certain is no abbreviation to ask about ("RA 12" in a right heart cath is not room air).
            s.certain.append(r)
        }
        for f in reading.findings { out.add(f) }
    }

    // MARK: The airway at handoff

    /// A bare "tube out" is left alone (a chest tube, a drain); "ETT out" and "LMA out" are the airway.
    static let extubatedRx = NoteRx(#"\b(?:extubated|(?:deep|awake|smooth|uneventful)\s+extubation|extubation(?:\s+(?:in|at)\s+(?:the\s+)?(?:or|end(?:\s+of\s+(?:the\s+)?case)?))?|(?:lma|i-?gel|sga|supraglottic(?:\s+airway)?|ett|et\s+tube|endotracheal\s+tube)\s+(?:out|removed|pulled|came\s+out))\b"#)
    /// "arrives intubated" is the airway on arrival (the Preop tab's), not the airway at handoff.
    static let intubatedRx = NoteRx(#"\b(?:remains?|remained|left|still|kept|stays?|stayed|transferred|transported|going|went)\s+intubated\b|\bintubated(?=\s+to\s+(?:the\s+)?(?:\w{0,2}icu|intensive\s+care)\b)|\bintubated\s+(?:to|for|on)\s+(?:the\s+)?(?:icu|unit|transport|transfer|handoff)\b|\bre-?intubated\b|\bnot\s+(?:yet\s+)?extubated\b|\bunable\s+to\s+extubate\b|\bfailed\s+extubation\b|\bintubated\s+(?:(?:and|&)\s+|,\s*)(?:sedated|ventilated)\b"#)
    /// An extubation told as past ("extubated POD1", "extubated 2019"): not this case's.
    private static let extubatedPast = NoteRx(#"^\s*(?:(?:on\s+)?pod\s*\d|yesterday|last\s+(?:year|week|month|night|time)|\d+\s+(?:days?|weeks?|months?|years?)\s+ago|in\s+(?:19|20)\d\d|\(?(?:19|20)\d\d\)?)\b"#)
    /// "transferred intubated from OSH", "intubated on arrival": where the patient came from, not the handoff.
    private static let intubatedOrigin = NoteRx(#"^\s*(?:from\b|on\s+arrival\b|at\s+(?:an?\s+|the\s+)?(?:osh|outside)\b)"#)
    /// "not reintubated", "did not need to be reintubated".
    private static let notReintubated = NoteRx(#"(?:\b(?:not|never|no|without|w/o)|n['’]t)\s+(?:(?!and\b|but\b|then\b)\w+\s+){0,5}$"#)
    /// "hx failed extubation 2019": history.
    private static let historyLead = NoteRx(#"\b(?:hx|h/o|history\s+of|prior|previous|past|s/p)\s+(?:of\s+)?(?:a\s+)?$"#)
    /// "not extubated", "unable to be extubated", "wasn't yet extubated": the tube stays.
    private static let extubationDenied = NoteRx(#"(?:\b(?:not|never|no|without|unable\s+to\s+be|could\s+not\s+be|cannot\s+be)|n['’]t)\s+(?:(?:yet|been|be|to\s+be|being|able\s+to\s+be|successfully|safely|for)\s+)*$"#)
    /// "plan to extubate in ICU", "will be extubated once warm": a plan, not the airway now.
    private static let extubationPlanned = NoteRx(#"\b(?:plan\w*|will|to\s+be|aim\w*|consider\w*|anticipat\w*|expect\w*|if|once|until|await\w*|pending|possible|likely|goal)\b[\s:]*(?:\w+\s+){0,3}$"#)
    /// The noun as a plan or a deferral: "for extubation", "delayed extubation", "extubation deferred".
    private static let extubationNounPlanned = NoteRx(#"\b(?:for|delayed|deferred|planned|possible|anticipated|expected)\s+(?:(?:possible|delayed|early|planned)\s+)?$"#)
    private static let extubationDeferred = NoteRx(#"^\s*(?:(?:was|is|will\s+be|to\s+be)\s+)?(?:deferred|delayed|planned|postponed|criteria|not\b|failed|later|tomorrow|pending|trial|in\s+(?:the\s+)?\w*(?:icu|unit)\b|(?:on\s+)?pod\s*\d)"#)

    private static func readAirwayAtEnd(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        let text = s.text
        let ns = text as NSString
        var value: String?
        var ranges: [NSRange] = []
        // The later state first: "extubated, then reintubated" remains intubated.
        var skipped: [NSRange] = []
        for m in intubatedRx.all(text) {
            let said = ns.substring(with: m.range).lowercased()
            let p = around(m.range, in: text)
            let before = sameSentence(p.before)
            let again = said.hasPrefix("reintubated") || said.hasPrefix("re-intubated")
            let failed = said.hasPrefix("failed")
            // History ("failed extubation 2019"), a denial ("not reintubated") or where they came from: not read, and
            // the words stay for the user to see.
            if ((failed || again) && extubatedPast.first(p.after) != nil) || (again && notReintubated.first(before) != nil)
                || (failed && historyLead.first(before) != nil) || intubatedOrigin.first(p.after) != nil {
                skipped.append(m.range)
                continue
            }
            ranges.append(m.range)
            if value == nil { value = "intubated" }
        }
        for m in extubatedRx.all(text) {
            if skipped.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) { continue }
            if extubatedPast.first(ns.substring(from: m.range.location + m.range.length)) != nil { continue }
            let p = around(m.range, in: text)
            let before = sameSentence(p.before)
            // A plan or a deferral is not the airway at handoff; only a denial right before the word keeps the tube
            // ("weaned off norepi and extubated" is extubated).
            if extubationPlanned.first(before) != nil { continue }
            if ns.substring(with: m.range).lowercased().contains("extubation"),
               extubationNounPlanned.first(before) != nil || extubationDeferred.first(p.after) != nil { continue }
            ranges.append(m.range)
            if value == nil { value = extubationDenied.first(before) != nil ? "intubated" : "extubated" }
        }
        guard let value else { return }
        for r in ranges { s.mask(r) }
        // "ETT out" is the tube for certain: the abbreviation is not asked about.
        s.certain += ranges
        let r = c.record
        let instrumented = r.arrivesWithAirway || PatientAirway.intubationChosen(r) || PatientAirway.lmaChosen(r) || !r.tube.trimmingCharacters(in: .whitespaces).isEmpty
        out.add(PatientNoteFinding(id: "airway-end", section: intraop, label: value == "intubated" ? "At handoff: remains intubated" : "At handoff: extubated",
                                   change: .airwayAtEnd(value), note: instrumented ? nil : "The airway course has no intubation or LMA yet."))
    }

    // MARK: The disposition

    /// Where the patient goes, after a word that says so ("to ICU", "→ PACU", "dispo: floor", "then home"); group 1 the
    /// place, group 2 "fast track" (Status & Plan's own chip). "from ICU" is where they came from, and "ICU" alone is
    /// not read.
    static let dispositionRx = NoteRx(#"(?:\b(?:to|dispo(?:sition)?|destination|admit(?:ted)?\s+to|going|headed|plan(?:ned)?|then|post-?op(?:erative(?:ly)?)?)\b\s*[:=]?\s*|(?:→|->|=>)\s*)(?:the\s+|a\s+|an\s+)?((?:(?:cv|ct|pc|s|m|n|c|t)icu|(?:neuro|cardiac|surgical|medical|cardiothoracic|cardiovascular)\s+icu|icu)|intensive\s+care(?:\s+unit)?|pacu|recovery(?:\s+room)?|floor|ward|home|same[- ]day(?:\s+discharge)?|(?-i:SDD)|day[- ]case|day\s+surgery(?:\s+unit)?|(?-i:DSU))\b|\b(fast[- ]?track(?:ed)?)\b"#)
    /// After the place: a stay that was, not where they go ("admitted to ICU 2 days ago", "to the floor on POD2").
    private static let dispositionNotAfter = NoteRx(#"^\s*(?:\d+\s+(?:days?|weeks?|months?)\s+ago|yesterday|last\s+\w+|(?:on\s+)?pod\s*\d|stay|admission|course|for\s+\d|preop\w*|pre-?operatively|x\s*\d|(?:in\s+)?\(?(?:19|20)\d\d)\b"#)
    /// Before the cue: told as past ("was admitted to ICU", "previously transferred to the floor").
    private static let dispositionNotBefore = NoteRx(#"\b(?:was|were|been|previously|preop\w*|pre-?operatively|history\s+of|h/o|s/p)\s+(?:(?:admitted|transferred|moved|sent|taken|discharged)\s+)?$"#)
    /// "not going to ICU", "did not go to ICU": that place is not the disposition.
    private static let dispositionDenied = NoteRx(#"(?:\b(?:not|never|no)|n['’]t)\s+(?:(?!and\b|but\b|then\b)\w+\s+){0,2}$"#)
    /// On the Preoperative bar a place is a disposition only as a plan: the cue is itself one ("dispo: ICU", "plan
    /// ICU", "then home") or the sentence has a planning word; "admitted to ICU with septic shock" is where they are.
    private static let dispositionOwnPlan = NoteRx(#"^(?:dispo|destination|plan|then|post-?op|→|->|=>)"#)
    private static let dispositionPlanned = NoteRx(#"\b(?:plan\w*|post-?op\w*|dispo\w*|destination|anticipat\w*|expect\w*|book\w*|request\w*)\b"#)

    /// The catalog's disposition for a place word.
    static func disposition(for word: String) -> String? {
        let w = word.lowercased()
        if w.contains("icu") || w.contains("intensive") { return "ICU" }
        if w.hasPrefix("pacu") || w.hasPrefix("recovery") { return "PACU" }
        if w.hasPrefix("floor") || w.hasPrefix("ward") { return "Ward" }
        if w.hasPrefix("home") || w.hasPrefix("same") || w.hasPrefix("sdd") || w.hasPrefix("day") || w.hasPrefix("dsu") { return "Same-day discharge" }
        return nil
    }

    private static func readDisposition(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut, preopPlace: Bool) {
        let text = s.text
        let ns = text as NSString
        var chosen: (value: String, note: String?)?
        var ranges: [NSRange] = []
        var denied: [NSRange] = []
        for m in dispositionRx.all(text) {
            if dispositionNotAfter.first(ns.substring(from: m.range.location + m.range.length)) != nil { continue }
            if dispositionNotBefore.first(ns.substring(to: m.range.location)) != nil { continue }
            let sentence = sentenceRange(m.range, in: text)
            if dispositionDenied.first(ns.substring(with: NSRange(location: sentence.location, length: m.range.location - sentence.location))) != nil {
                denied.append(m.range)
                continue
            }
            if preopPlace, group(m, 2, text) == nil, dispositionOwnPlan.first(ns.substring(with: m.range)) == nil,
               dispositionPlanned.first(ns.substring(with: sentence)) == nil { continue }
            if group(m, 2, text) != nil {
                // Fast track is one of Status & Plan's own disposition chips (StatusPlanCard.dispositionChips), stored
                // as its label.
                ranges.append(m.range)
                if chosen == nil { chosen = ("Fast track", nil) }
                continue
            }
            guard let word = group(m, 1, text), let value = disposition(for: word) else { continue }
            ranges.append(m.range)
            if chosen == nil { chosen = (value, nil) }
        }
        guard let chosen else { return }
        // A denied place beside the chosen one ("not going to ICU, to floor") is read too, not left as unread text.
        for r in ranges + denied { s.mask(r) }
        out.add(PatientNoteFinding(id: "disposition", section: intraop, label: "Disposition: " + chosen.value, change: .disposition(chosen.value), note: chosen.note))
    }

    // MARK: The cardiac answers

    /// "no cardiac symptoms", "denies cardiac sx", "asymptomatic from a cardiac standpoint", "cardiac symptoms: none".
    static let noCardiacSymptoms = NoteRx(#"\b(?:no|denies|denied|without|negative\s+for|neg\s+for|free\s+of|nil)\s+(?:(?:active|current|any)\s+)?(?:cardiac|cardiovascular|anginal|(?-i:CV))\s+(?:symptoms?|sx|s/s|signs?(?:\s+(?:or|and)\s+symptoms?)?|symptoms?\s+(?:or|and)\s+signs?|complaints?)\b|\b(?:cardiac|cardiovascular|(?-i:CV))\s+(?:symptoms?|sx|s/s|signs?)\s*[:=]?\s*(?:none|nil|negative|neg|denied|denies|no)\b|\basymptomatic\s+(?:from\s+a\s+)?(?:cardiac|cardiovascular|(?-i:CV))(?:\s+(?:standpoint|perspective|point\s+of\s+view))?|\b(?:cardiac|cardiovascular|cardiac-?ally)\s+asymptomatic\b"#)
    /// "no acute cardiac conditions", "no active cardiac issues", "acute cardiac conditions: none".
    static let noAcuteCardiac = NoteRx(#"\b(?:no|denies|without|negative\s+for|free\s+of|nil)\s+(?:(?:active|current)\s+)?(?:acute|active|unstable)\s+(?:cardiac|cardiovascular)\s+(?:conditions?|issues?|problems?)\b|\b(?:acute|active)\s+cardiac\s+conditions?\s*[:=]?\s*(?:none|nil|no|negative|neg)\b"#)

    private static func readCardiacAnswers(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        let text = s.text
        if let m = noCardiacSymptoms.first(text) {
            s.mask(m.range)
            route(PatientNoteFinding(id: "cardiac:symptoms", section: PatientNote.Part.assessment, label: "Cardiac symptoms or signs: No",
                                     change: .cardiacAnswer("symptoms", false)), s.original, c, &out)
        }
        if let m = noAcuteCardiac.first(text) {
            s.mask(m.range)
            route(PatientNoteFinding(id: "cardiac:acute", section: PatientNote.Part.assessment, label: "Acute cardiac conditions: No",
                                     change: .cardiacAnswer("acute", false)), s.original, c, &out)
        }
    }

    // MARK: The stress test

    /// A stress test named: its kind in group 1 (dobutamine), 2 (exercise) or 3 (pharmacologic or nuclear); a plain
    /// "stress test" or "stress echo" names none. "Stress dose" steroids are not one.
    /// A bare sestamibi, SPECT or perfusion scan is not one either (a parathyroid scan, a V/Q scan): each needs its
    /// cardiac or stress word.
    /// A bare "dobutamine" is a drip, a bare "treadmill" is exercise and a bare "dipyridamole" the antiplatelet drug: each
    /// needs its test word.
    static let stressCue = NoteRx(#"\b(?:((?-i:DSE)|dobutamine\s+stress(?:\s+(?:echo\w*|test))?|dobutamine\s+echo\w*)|(exercise\s+(?:stress|treadmill)(?:\s+(?:test|echo\w*|ecg|ekg))?|treadmill\s+(?:stress\s+)?test|bruce\s+protocol)|(lexiscan|regadenoson(?:\s+stress)?|adenosine\s+stress|dipyridamole\s+stress|persantine\s+stress|pharmacologic(?:al)?\s+stress(?:\s+test)?|nuclear\s+stress(?:\s+test)?|myoview|(?-i:MPI)|(?:cardiac|myocardial|stress|nuclear)\s+(?:sestamibi|(?-i:MIBI)|(?-i:SPECT))|sestamibi\s+stress|myocardial\s+perfusion\s+(?:scan|imaging|study))|stress\s+(?:test(?:ing)?|echo\w*|ecg|ekg|imaging|study|mpi|perfusion))\b"#)
    /// "ETT" read as the exercise treadmill test (the context or the user chose it; MedAbbreviations' ett-treadmill).
    private static let ettToken = NoteRx(#"(?-i:\bETT\b)"#)
    private static let stressEquivocal = NoteRx(#"\b(?:equivocal|non-?diagnostic|indeterminate|inconclusive|borderline|submaximal)\b"#)
    /// A result said outright: "negative", "no ischemia", "no evidence of ischemia". "Not negative" is not one.
    private static let stressNegative = NoteRx(#"\b(?<!not\s)(?:neg(?:ative)?(?:\s+for\s+(?:inducible\s+)?ischemi\w*)?|no\s+(?:evidence\s+of\s+)?(?:(?:inducible|reversible|significant)\s+)?(?:ischemi\w*|defects?|perfusion\s+defects?|wall[- ]motion\s+abnormalit\w*|(?-i:WMA))|without\s+(?:inducible\s+)?ischemi\w*|non-?ischemic)\b"#)
    /// A soft word for a negative test: "normal", "unremarkable", "low-risk". It is the result only when the piece names no
    /// positive finding, and never when it describes something else ("normal EF", "normal LV function") or is denied
    /// ("not normal").
    private static let stressNormal = NoteRx(#"\b(?<!not\s)(?:(?:normal|unremarkable|(?-i:WNL))(?!\s+(?:(?-i:EF|LVEF|LV|RV|BP|HR|ECG|EKG)\b|ejection|systolic|diastolic|function|size|heart\s+rate|blood\s+pressure|rhythm|sinus|baseline|resting|rest\b|chambers?|valves?))|low[- ]risk)\b"#)
    private static let stressPositive = NoteRx(#"\b(?:positive(?:\s+for\s+(?:inducible\s+)?ischemi\w*)?|pos|abnormal|not\s+normal|(?:inducible|reversible)\s+(?:ischemi\w*|defects?|perfusion\s+defects?)|ischemi\w*|(?:new\s+)?wall[- ]motion\s+abnormalit\w*|high[- ]risk|(?-i:WMA))\b"#)
    /// Not a result yet, or none was had: nothing is filed. The words sit right before the test ("no stress test",
    /// "needs a DSE") or right after it ("stress test pending"); a "no" elsewhere in the sentence ("no CP and stress
    /// test negative") is not the test's.
    private static let stressNotDoneBefore = NoteRx(#"\b(?:no|not|never|without|denies|w/o|pending|ordered|scheduled|planned|recommend\w*|needs?|consider\w*|should\s+(?:have|get|undergo)|awaiting|declined|refused|deferred|unable\s+to\s+(?:do|complete|perform|tolerate)|to\s+(?:have|get|undergo)|will\s+(?:have|get|need|undergo))\s+(?:(?:an?|the|for|to\s+have|had|prior|previous|recent|any|formal|record\s+of|repeat|outpatient|preop\w*|further)\s+)*$"#)
    private static let stressNotDoneAfter = NoteRx(#"^\s*[:\-]?\s*(?:(?:is|was|has\s+been|to\s+be|still)\s+)*(?:pending|ordered|scheduled|planned|recommended|not\s+(?:done|performed|yet|completed)|never\s+(?:done|had|performed)|awaiting|declined|refused|deferred|to\s+be\s+done|cancel\w*|needed|unable\s+to\s+(?:complete|tolerate|perform|do))\b"#)
    /// What may stand between the test and its date ("DSE negative 2023", "stress test (03/2025)"), and what makes a
    /// year another thing's ("DSE negative prior to 2015 CABG").
    private static let stressDateGap = NoteRx(#"^[\s:(\-–]*(?:[\w/]+[\s:(\-–]+){0,4}$"#)
    private static let stressDateOther = NoteRx(#"\b(?:prior|before|after|since|until|s/p|status\s+post|cabg|pci|stent\w*|mi|surgery|repair)\b"#)
    private static let stressDateLead = NoteRx(#"^\s*(?:(?:in|from)\s+)?$"#)
    /// A date in the piece: a year, a month and year ("03/2025"), or (1.12) a full date ("03/14/2025"). Groups: month, day, year.
    private static let stressDate = NoteRx(#"\b(?:(\d{1,2})[/.-](?:(\d{1,2})[/.-])?)?((?:19|20)\d\d)\b"#)

    /// The chip's text, short enough for one line at 375 pt: "DSE negative (03/2025)", "Exercise stress positive",
    /// "Stress test equivocal". The record's own wording (PatientStressTest.summary) is the long form.
    static func stressText(_ t: PatientStressTest) -> String {
        var head: String
        switch t.kind {
        case .dobutamine?: head = "DSE"
        case .exercise?: head = "Exercise stress"
        default: head = "Stress test"
        }
        if let r = t.result { head += " " + r.label.lowercased() }
        if !t.date.isEmpty { head += " (" + t.date.text + ")" }
        return head
    }

    private static func readStressTest(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut) {
        let text = s.text
        var cue: (range: NSRange, kind: PatientStressTest.Kind?)?
        if let m = stressCue.first(text) {
            let kind: PatientStressTest.Kind? = group(m, 1, text) != nil ? .dobutamine : (group(m, 2, text) != nil ? .exercise : (group(m, 3, text) != nil ? .other : nil))
            cue = (m.range, kind)
        } else if let m = ettToken.all(text).first(where: { c.means("ett-treadmill", at: $0.range, confirmed: true) }) {
            cue = (m.range, .exercise)
        }
        guard let cue else { return }
        // The test's own sentence within its comma piece: "denies CP/SOB. DSE negative 2024" reads the second.
        let ns = text as NSString
        let piece = sentenceRange(cue.range, in: text)
        let pieceText = ns.substring(with: piece)
        let cueEnd = cue.range.location + cue.range.length
        let pieceEnd = piece.location + piece.length
        let beforeText = ns.substring(with: NSRange(location: piece.location, length: cue.range.location - piece.location))
        let afterText = ns.substring(with: NSRange(location: cueEnd, length: pieceEnd - cueEnd))
        // "no stress test", "stress test pending": nothing, and those words are not history either.
        let notBefore = stressNotDoneBefore.first(beforeText)
        let notAfter = stressNotDoneAfter.first(afterText)
        if notBefore != nil || notAfter != nil {
            let a = notBefore.map { piece.location + $0.range.location } ?? cue.range.location
            let b = notAfter.map { cueEnd + $0.range.location + $0.range.length } ?? cueEnd
            s.mask(NSRange(location: a, length: b - a))
            return
        }
        var t = PatientStressTest(kind: cue.kind)
        var parts = [cue.range]
        func inPiece(_ m: NSTextCheckingResult) -> NSRange { shifted(m.range, piece.location) }
        // The result. Equivocal first. A positive finding is one that is neither denied ("no ischemia") nor part of a negative
        // phrase. It wins over a soft "normal" said of something else ("positive for ischemia with normal EF"); beside an
        // outright "negative" the two disagree and the result is left for the user.
        if let m = stressEquivocal.first(pieceText) {
            t.result = .equivocal
            parts.append(inPiece(m))
        } else {
            let negative = stressNegative.all(pieceText)
            let normal = stressNormal.all(pieceText)
            let positive = stressPositive.all(pieceText).first { p in
                !pieceNegated(p.range, in: pieceText)
                    && !(negative + normal).contains { NSIntersectionRange($0.range, p.range).length > 0 }
            }
            if let p = positive {
                if negative.isEmpty {
                    t.result = .positive
                    parts.append(inPiece(p))
                }
            } else if let m = negative.first ?? normal.first {
                t.result = .negative
                parts.append(inPiece(m))
            }
        }
        // The test's own date: the first after it with nothing else dated in between ("DSE negative 03/2025"), else one
        // right before it ("2023 stress test negative"). "CABG 2015 DSE 2023" dates the test 2023.
        var dated: (range: NSRange, month: Int?, day: Int?, year: Int)?
        func date(_ m: NSTextCheckingResult, in str: String, at base: Int) -> (range: NSRange, month: Int?, day: Int?, year: Int)? {
            guard let y = group(m, 3, str).flatMap({ Int($0) }) else { return nil }
            let month = group(m, 1, str).flatMap { Int($0) }.flatMap { (1...12).contains($0) ? $0 : nil }
            // A day only with a month, and only a real one (PatientMonthYear drops an impossible day).
            let day = month == nil ? nil : group(m, 2, str).flatMap { Int($0) }
            return (shifted(m.range, base), month, day, y)
        }
        for m in stressDate.all(afterText) {
            let gap = (afterText as NSString).substring(to: m.range.location)
            if stressDateGap.first(gap) != nil, stressDateOther.first(gap) == nil {
                dated = date(m, in: afterText, at: cueEnd)
                break
            }
        }
        if dated == nil, let m = stressDate.all(beforeText).last {
            let before = beforeText as NSString
            let between = before.substring(from: m.range.location + m.range.length)
            if between.trimmingCharacters(in: CharacterSet(charactersIn: " :(-")).isEmpty, stressDateLead.first(before.substring(to: m.range.location)) != nil {
                dated = date(m, in: beforeText, at: piece.location)
            }
        }
        if let d = dated {
            t.date = PatientMonthYear(month: d.month, day: d.day, year: d.year)
            parts.append(d.range)
        }
        // A bare "stress test" with no result, kind or date records nothing: left for the user to see unread.
        guard t.kind != nil || t.result != nil || !t.date.isEmpty else { return }
        // What was read is masked; another thing's date between the parts ("CABG 2015") stays for the other readers.
        parts.sort { $0.location < $1.location }
        var merged: [NSRange] = [parts[0]]
        for p in parts.dropFirst() {
            let last = merged[merged.count - 1]
            let lastEnd = last.location + last.length
            let gap = p.location > lastEnd ? ns.substring(with: NSRange(location: lastEnd, length: p.location - lastEnd)) : ""
            if p.location <= lastEnd || (stressDate.first(gap) == nil && stressDateOther.first(gap) == nil) {
                merged[merged.count - 1] = NSUnionRange(last, p)
            } else {
                merged.append(p)
            }
        }
        for r in merged { s.mask(r) }
        s.certain.append(cue.range)
        route(PatientNoteFinding(id: "stress", section: PatientNote.Part.assessment, label: "Stress test: " + stressText(t), change: .stressTest(t)), s.original, c, &out)
    }

    // MARK: Intraoperative events

    /// What happens in a case, as the Events page's prompt lists it: filed as the comma piece it sits in ("hypotension
    /// after induction"). Uppercase-only abbreviations (AF, VT, MH, PTX) so "mh" in a word is not one; "VT 450" is a
    /// tidal volume.
    static let eventRx = NoteRx(#"\b(?:hypotension|hypotensive|(?<!pulmonary )(?<!portal )(?<!intracranial )hypertension|hypertensive(?:\s+(?:episode|urgency|emergency))?|bradycardi[ac]|brady|tachycardi[ac]|desaturat\w*|desats?|hypoxi\w*|hypox(?:a)?emi\w*|bronchospasm|laryngospasm|arrhythmi\w*|dysrhythmi\w*|(?-i:(?:AF|SVT|VT|VF|PEA))(?!\s*\d)|a-?fib|atrial\s+fibrillation|ventricular\s+(?:tachycardia|fibrillation)|asystole|cardiac\s+arrest|code\s+blue|(?-i:ROSC)|anaphyla\w+|bleeding|h(?:a)?emorrhag\w*|massive\s+transfusion|(?-i:MTP)|aspirat\w+|malignant\s+hyperthermia|(?-i:MH)|high\s+(?:peak|airway|inspiratory)\s+pressures?|pneumothorax|(?-i:PTX)|(?:air|venous\s+air|fat|amniotic\s+fluid|pulmonary)\s+embol\w+|(?-i:VAE)|st[- ](?:changes?|depressions?|elevations?)|stridor|transfusion\s+reaction|(?-i:TRALI|TACO)|hyperkal(?:a)?emi\w*|hypokal(?:a)?emi\w*|hypoglyc(?:a)?emi\w*|hyperglyc(?:a)?emi\w*|hypothermi\w*|hyperthermi\w*|acidosis|coagulopath\w*|vasoplegi\w*|protamine\s+reaction|seizures?|awareness|dental\s+(?:injury|damage|trauma)|(?:chipped|broken|loose|lost)\s+(?:tooth|teeth)|corneal\s+abrasion|nerve\s+injury|extravasat\w*|infiltrated\s+(?:iv|line|piv)|oliguri\w*|anuri\w*|difficult\s+(?:ventilation|oxygenation)|can'?t\s+(?:intubate|ventilate)|(?-i:CICO)|failed\s+(?:block|spinal|epidural)|(?:high|total)\s+spinal|(?-i:LAST)|local\s+an(?:a)?esthetic\s+(?:systemic\s+)?toxicity|h(?:a)?emodynamic(?:ally)?\s+(?:instability|unstable)|ischemia|ischemic\s+(?:changes?|event)|wall[- ]motion\s+abnormalit\w*|low\s+cardiac\s+output|(?-i:LCOS)|difficult\s+(?:separation|wean(?:ing)?)\s+from\s+(?:bypass|cpb|pump)|(?:return(?:ed)?|back)\s+(?:on|to)\s+(?:bypass|pump|cpb))\b"#)
    /// Connectors a piece starts with, not part of the event ("and bronchospasm on emergence").
    private static let eventLead = NoteRx(#"^(?:(?:and|then|with|for|also|plus|&|\+)\s+)+"#)
    /// Event words the history and allergy readers read too (PatientNote's htn, af, arrhythmia, seizure, bleeding, mh,
    /// awareness and cad rules; a reaction in an allergy's brackets): "hypertension, diabetes", "afib on apixaban",
    /// "seizure disorder on keppra", "bleeding disorder", "allergies: PCN (anaphylaxis)". A piece with one of these is an
    /// event only when it names a point of the case (eventCasePoint) or, on the Intraoperative tab, the drug it followed
    /// (eventAgent); otherwise it is left to those readers, which file the problem or the allergy as they did in 1.10.
    static let eventHistoryRx = NoteRx(#"\b(?:hypertension|(?-i:HTN)|a[-. ]?fib|atrial\s+(?:fibrillation|flutter)|(?-i:AF|AFL|PAF|SVT|VT|WPW)|arrhythmi\w*|dysrhythmi\w*|bradyarrhythmi\w*|heart\s+block|sick\s+sinus|tachy[- ]?brady\w*|hypertensive\s+(?:urgency|emergency|crisis)|seizures?|epilepsy|bleeding\s+(?:disorder|diathesis)|coagulopath\w*|von\s+willebrand|h(?:a)?emophilia|anaphyla\w+|aspirat\w+|ischemia|(?:malignant\s+hyperthermia|(?-i:MH))(?=\s+(?:susceptib\w*|hx|history|family|precautions?|risk|negative|testing|workup|trigger\w*))|awareness)\b"#)
    /// When in the case something happened: a point of the case after a timing word ("after induction", "on emergence",
    /// "post-bypass", "with protamine", "s/p induction"), "intraop", "in the OR", "mid-case", a clock time ("at 14:30",
    /// "@ 0915"). The only words that make an event of a word the history readers read too ("hypertension with
    /// incision"), on either place.
    static let eventCasePoint = NoteRx(#"(?:\b(?:(?:after|post|on|at|during|with|following|upon|before|pre|since|around|through(?:out)?|prior\s+to|s/p|status\s+post)[- ]\s*(?:the\s+|a\s+)?(?:skin\s+|surgical\s+)?(?:induction|intubation|laryngoscopy|airway\s+manipulation|emergence|extubation|incision|sternotomy|positioning|proning|prone|flip|turn(?:ing)?|closing|closure|bypass|(?-i:CPB)|pump|cross[- ]?clamp\w*|unclamp\w*|declamp\w*|reperfusion|protamine|cement\w*|tourniquet(?:\s+(?:release|deflation|down|up))?|insufflation|pneumoperitoneum|transfusion|manipulation|traction|retraction|release|arrival|transport|handoff|(?:the\s+)?case)|intra-?op(?:erative(?:ly)?)?|in\s+the\s+(?:or|room)|on\s+the\s+table|mid-?case|at\s*(?:\d{1,2}:\d{2}|\d{4}))|@\s*(?:\d{1,2}:\d{2}|\d{4}))\b"#)
    /// A drug or product an event followed ("anaphylaxis after cefazolin", "to rocuronium", "with the bolus"), or what
    /// showed it ("on TEE"). Group 1 is the word before the drug: on Summary & Handoff only one that says when ("after",
    /// "following", "post", "during") counts, so "anaphylaxis to rocuronium" there stays with the history readers.
    static let eventAgent = NoteRx(#"\b(?:(after|following|post|during|with|to)[- ]\s*(?:the\s+|a\s+)?(?:antibiotics?|(?-i:abx)|cefazolin|ancef|vancomycin|vanc|rocuronium|roc|succinylcholine|sux|sugammadex|neostigmine|contrast|latex|chlorhexidine|(?-i:PRBC|FFP)|platelets|blood\s+products?|bolus)|on\s+(?:the\s+)?(?-i:TEE|TOE))\b"#)
    private static let eventAgentTimed: Set<String> = ["after", "following", "post", "during"]
    /// How an event went ("transient", "x 5 min", "requiring esmolol", "treated with", "to the 70s"): on Summary &
    /// Handoff this makes an event of a word the history readers do not read ("hypotension requiring phenylephrine"),
    /// never of one they do ("hypertension treated with lisinopril"). "new", "resolved" and "episodes of" say nothing of
    /// the case (the history tells a problem as new or resolved too), so they are not among them.
    static let eventManner = NoteRx(#"\b(?:transient|brief(?:ly)?|x\s*\d+\s*(?:min|minutes?|sec|seconds?)|requir(?:ed|ing)|treated\s+with|responded\s+to|(?:to|into)\s+(?:the\s+)?\d{2,3}s?)\b"#)
    /// Words that say a piece is history, whatever else it says: "hx MH", "family history of MH", "h/o GI bleeding",
    /// "orthostatic hypotension", "laryngospasm ... years ago", "last year", "hypertension on arrival to clinic",
    /// "hypoxemia requiring home O2", "bleeding risk", "on 3 medications". Such a piece is never an event, on either
    /// place; the note reader reads it as it did in 1.10.
    static let eventHistoryMark = NoteRx(#"\b(?:hx|h/o|history|pmhx?|fhx|(?-i:FH)|family|familial|mother|father|brother|sister|siblings?|parents?|grand(?:mother|father|parents?)|aunt|uncle|cousin|s/p|status\s+post|prior(?!\s+to\b)|previous(?:ly)?|in\s+the\s+past|remote|known|chronic(?:ally)?|at\s+baseline|orthostatic|postural|nocturnal|exertion\w*|exercise[- ]induced|childhood|as\s+a\s+(?:child|kid|teen\w*)|\d+\s*(?:days?|weeks?|wks?|months?|mos?|years?|yrs?)\s+ago|(?:for|x)\s*\d+\s*(?:months?|mos?|years?|yrs?)|last\s+(?:year|month|week|night|time|admission|an(?:a)?esthe\w+|surgery|operation|case|procedure|epidural|spinal|block|delivery|pregnancy|intubation)|yesterday|pod\s*\d+|pre-?op(?:erative(?:ly)?)?|home|outpatient|clinic|office|(?-i:PCP|ED|ER|GI|UGIB|LGIB|URI|PFTs?|TTE)|gastrointestinal|rectal|menstrual|menses|(?:dental|tooth|teeth)\s+extractions?|stress\s+test\w*|sleep\s+study|holter|hospitali[sz]\w+|admi(?:tted|ssion)\s+(?:for|with|last|in)|risk|precautions?|susceptib\w*|disorder|disease|pacemaker|dialysis|midodrine|fludrocortisone|droxidopa|ulcers?|hemorrhoid\w*|diverticul\w*|menorrhagia|melena|hematochezia|hematemesis|(?:on|from|takes|taking|(?<!treated )with)\s+(?:(?:\d+|a|an|his|her|home|chronic|daily|multiple)\s+){0,2}(?:meds?|medications?|agents?|anticoagula\w+|blood\s+thinners?|beta[- ]?blockers?|ace[- ]?inhibitors?|(?-i:ACEi|ARB|PPI|AEDs?|BB|DOAC|NOAC|CPAP|BiPAP)|statins?|steroids?|antiepileptics?|anticonvulsants?|antiarrhythmics?|antihypertensives?))\b"#)
    /// A year ("MH after induction 1998", "in 2015"): history. Not a clock time ("at 2015"), a volume ("EBL 2000",
    /// "2000 mL") or a dose ("2000 units").
    static let eventYear = NoteRx(#"(?<![\d@~=])(?<!\d[:.])(?<!@ )(?<!at )(?<!: )(?<!ebl )(?<!uop )(?<!ivf )(?<!lr )(?<!ns )(?<!loss )(?<!output )(?<!saver )(?<!crystalloid )(?<!albumin )(?:19|20)\d\d(?!\d)(?![:.]\d)(?!\s*(?:ml|mls|cc|mcg|mg|units?|u|l|g|j)\b)"#)
    /// A reaction that is the event's own name: its "reaction to" is not the allergy reader's cue.
    static let eventOwnReaction = NoteRx(#"\b(?:anaphyla\w+|transfusion|protamine)\s+reactions?\b"#)
    /// A history list begun earlier in the sentence ("h/o laryngospasm, bronchospasm", "PMH: HTN, seizures"): what
    /// follows in it is history unless it names a point of the case.
    static let eventHistoryLead = NoteRx(#"\b(?:hx|h/o|history|pmhx?|fhx|(?-i:FH)|past\s+medical)\b"#)
    /// The reaction an allergy list gives ("allergies: rocuronium, anaphylaxis with induction"): in such a list it is
    /// the allergy's, whatever follows it.
    static let eventAllergyReaction = NoteRx(#"\banaphyla\w+"#)
    /// A piece that opens as a tracing's report ("ECG sinus brady", "EKG: AF") describes the tracing, not the case, unless
    /// it names a point of the case ("ECG ST depression after induction").
    static let eventReport = NoteRx(#"^\s*(?:ecg|ekg|12[- ]lead)\b"#)
    /// "baseline" said of the event word itself ("baseline bradycardia", "baseline sinus brady"): the patient's usual
    /// state, the history's. Not "30% below baseline" or "back to baseline", which tell the case.
    static let eventBaseline = NoteRx(#"\bbaseline\s+(?:(?:sinus|mild|moderate|severe|resting|asymptomatic)\s+)?$"#)
    /// A word that leads to what treated the event or what it went with ("requiring", "treated with", "on").
    static let eventConnector = NoteRx(#"\b(?:requir(?:ed|ing|es)|need(?:ed|ing|s)|treated\s+with|responded\s+to|responsive\s+to|given|started\s+on|on|with|to)(?=\s{2,})"#)
    /// The same words left at the end of an event's text with nothing after them.
    static let eventDangling = NoteRx(#"(?:\s+(?:requir(?:ed|ing|es)|need(?:ed|ing|s)|treated\s+with|responded\s+to|responsive\s+to|given|started\s+on|on|with|to|and|then))+\s*$"#)

    /// Whether the event word follows "baseline" ("baseline bradycardia").
    static func saidOfBaseline(_ piece: String) -> Bool {
        let ns = piece as NSString
        return eventRx.all(piece).contains { eventBaseline.first(ns.substring(to: $0.range.location)) != nil }
    }

    /// Whether a piece names a diagnosis before its event word ("asthma with bronchospasm", "OSA with desaturations
    /// requiring CPAP", "CKD with hyperkalemia"): it tells the patient's problem, which the note reader files, and
    /// filing the piece as an event would lose the diagnosis.
    static func leadsWithDiagnosis(_ piece: String) -> Bool {
        guard let m = eventRx.first(piece), m.range.location > 0 else { return false }
        let before = (piece as NSString).substring(to: m.range.location)
        guard before.rangeOfCharacter(from: .letters) != nil else { return false }
        return PatientNote.read(before, askRoomAir: false).findings.contains { $0.id.hasPrefix("problem:") }
    }

    /// An event's words: what the other readers left of its piece (`seen`), with what one of them took after a word
    /// that leads to it put back from the piece as typed ("hypotension requiring" + the drip reader's "norepi 0.05"),
    /// so the text never stops at "requiring". Without the typed piece the dangling word is dropped.
    static func eventWording(seen: String, typed: String) -> String {
        var a = seen as NSString
        let b = typed as NSString
        if a.length == b.length {
            for m in eventConnector.all(seen) {
                let i = m.range.location + m.range.length
                var j = i
                while j < a.length, a.character(at: j) == 32 { j += 1 }
                let run = NSRange(location: i, length: j - i)
                guard run.length > 0, !b.substring(with: run).trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                a = a.replacingCharacters(in: run, with: b.substring(with: run)) as NSString
            }
        }
        var t = (a as String).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".:;")))
        t = stripped(eventLead, t)
        t = stripped(eventDangling, t)
        return t.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".:;")))
    }

    /// The text with a pattern's matches blanked, lengths kept.
    private static func blanked(_ rx: NoteRx, _ s: String) -> String {
        var ns = s as NSString
        for m in rx.all(s) where m.range.length > 0 {
            ns = ns.replacingCharacters(in: m.range, with: String(repeating: " ", count: m.range.length)) as NSString
        }
        return ns as String
    }

    /// `s` (the one line the readers read) with the line breaks of the line as it was typed put back: each was joined as
    /// one space, so every position stays put.
    private static func withLineBreaks(_ s: String, from line: String) -> String {
        let raw = line as NSString
        var ns = s as NSString
        guard raw.length == ns.length, line.rangeOfCharacter(from: .newlines) != nil else { return s }
        for i in 0..<raw.length {
            guard let u = UnicodeScalar(raw.character(at: i)), CharacterSet.newlines.contains(u) else { continue }
            ns = ns.replacingCharacters(in: NSRange(location: i, length: 1), with: "\n") as NSString
        }
        return ns as String
    }

    /// A sentence ends at this character: a line break, or a full stop followed by a space (not the end of "y.o.").
    private static func sentenceEnds(at i: Int, in ns: NSString) -> Bool {
        guard i >= 0, i < ns.length else { return false }
        let ch = ns.character(at: i)
        if ch == 10 || ch == 13 { return true }
        guard ch == 46, i + 1 < ns.length, ns.character(at: i + 1) == 32 || ns.character(at: i + 1) == 9 else { return false }
        return !(i >= 2 && ns.character(at: i - 2) == 46)
    }

    /// The part of the line an event sits in: its comma piece, within its sentence ("hx MH. Hypotension after induction"
    /// is two).
    private static func eventPiece(_ r: NSRange, in s: String) -> NSRange {
        let ns = s as NSString
        let p = pieceRange(r, in: s)
        var a = r.location
        var b = r.location + r.length
        while a > p.location, !sentenceEnds(at: a - 1, in: ns) { a -= 1 }
        while b < p.location + p.length, !sentenceEnds(at: b, in: ns) { b += 1 }
        return NSRange(location: a, length: b - a)
    }

    /// The sentence so far before a piece, back to a semicolon: where an allergy list or a history list it belongs to began.
    private static func eventLeadRange(_ p: NSRange, in s: String) -> NSRange {
        let ns = s as NSString
        var a = p.location
        while a > 0, ns.character(at: a - 1) != 59, !sentenceEnds(at: a - 1, in: ns) { a -= 1 }
        return NSRange(location: a, length: p.location - a)
    }

    /// Whether a piece with an event word is an event of this case. `lead` is the sentence before it. In order:
    /// 1. A piece with an allergy cue ("allergic to rocuronium (anaphylaxis)", "PCN allergy (anaphylaxis to cefazolin
    ///    too)") is the allergy reader's, always; so is an anaphylaxis later in an allergy list.
    /// 2. A piece that says it is history is the history readers', always: a history word (eventHistoryMark), a year, a
    ///    medicine the patient is on ("bleeding on warfarin"), looked for outside the case point so "prior to
    ///    induction" and "s/p bypass" are not history and "after extubation in 2015" is.
    /// 3. A point of the case makes the event.
    /// 4. Without one, a piece of an allergy list or a history list begun earlier in the sentence stays with it, and a
    ///    piece that opens as a tracing's report ("ECG sinus brady") describes the tracing.
    /// 5. A drug it followed makes the event (on Summary & Handoff only after a word that says when).
    /// 6. Without either, a word the history readers read too is theirs ("hypertension", "seizures resolved"); so is an
    ///    event word said of the baseline ("baseline bradycardia") or after a diagnosis ("asthma with bronchospasm").
    /// 7. Any other event word is an event on the Intraoperative tab; on Summary & Handoff it needs how it went.
    static func isEvent(_ piece: String, lead: String, strict: Bool) -> Bool {
        let allergyList = PatientNote.allergyCue.first(blanked(PatientNote.nkdaRx, lead)) != nil
        if PatientNote.allergyCue.first(blanked(PatientNote.nkdaRx, blanked(eventOwnReaction, piece))) != nil { return false }
        if allergyList, eventAllergyReaction.first(piece) != nil { return false }
        let rest = blanked(eventCasePoint, piece)
        if eventHistoryMark.first(rest) != nil || eventYear.first(rest) != nil || PatientNote.takenMedicineRx.first(rest) != nil { return false }
        if eventCasePoint.first(piece) != nil { return true }
        if allergyList || eventHistoryLead.first(lead) != nil || eventReport.first(piece) != nil { return false }
        let agent = eventAgent.all(piece).contains { m in
            guard strict else { return true }
            return group(m, 1, piece).map { eventAgentTimed.contains($0.lowercased()) } ?? false
        }
        if agent { return true }
        if eventHistoryRx.first(piece) != nil || saidOfBaseline(piece) || leadsWithDiagnosis(piece) { return false }
        return !strict || eventManner.first(piece) != nil
    }

    /// `strict` (Summary & Handoff, where the bar otherwise reads as the Preoperative tab's): every event needs its
    /// context, so "hypertension" typed there is the history it was in 1.10 and "bradycardia on emergence" the event.
    /// On either place a piece that says it is history or an allergy is left to those readers (isEvent). `typed` is the
    /// line before the other readers took their words from it, with its line breaks (withLineBreaks).
    private static func readEvents(_ s: inout QuickScan, _ c: QuickContext, _ out: inout QuickOut, strict: Bool, typed: String) {
        let text = s.text
        let ns = text as NSString
        // What an event is judged and worded by: what the other readers left, with the kept timing and any point of the
        // case one of them took ("after extubation", which the airway-at-handoff reader read as the extubation) put back.
        var seen = (ns.length > 0 ? s.restored(NSRange(location: 0, length: ns.length)) : "") as NSString
        if seen.length != ns.length { seen = ns }
        let was = typed as NSString
        if was.length == ns.length {
            for m in eventCasePoint.all(typed) where m.range.length > 0 {
                seen = seen.replacingCharacters(in: m.range, with: was.substring(with: m.range)) as NSString
            }
        }
        // A line break ends a piece as a full stop does ("HTN" on one line, "hypotension after induction" on the next).
        var broken = ns
        if was.length == ns.length {
            for i in 0..<was.length where was.character(at: i) == 10 {
                broken = broken.replacingCharacters(in: NSRange(location: i, length: 1), with: "\n") as NSString
            }
        }
        let lines = broken as String
        var pieces: [NSRange] = []
        for m in eventRx.all(text) {
            let p = eventPiece(m.range, in: lines)
            guard !pieces.contains(where: { NSEqualRanges($0, p) }) else { continue }
            guard pieceNegation.first(ns.substring(with: NSRange(location: p.location, length: m.range.location - p.location))) == nil else { continue }
            guard isEvent(seen.substring(with: p), lead: seen.substring(with: eventLeadRange(p, in: lines)), strict: strict) else { continue }
            pieces.append(p)
        }
        for p in pieces {
            let left = seen.substring(with: p)
            let t = eventWording(seen: left, typed: was.length == ns.length ? was.substring(with: p) : left)
            guard !t.isEmpty else { continue }
            s.mask(p)
            out.add(PatientNoteFinding(id: "event:" + t.lowercased(), section: intraop, label: "Event: " + t, change: .event(t)))
        }
    }

    /// The 1.11 patterns, for the test that each one compiles.
    static var patterns111: [NoteRx] {
        var out = [ecgCue, ecgNormal, ecgWord, extubatedRx, intubatedRx, extubatedPast, dispositionRx, dispositionNotAfter, dispositionNotBefore,
                   noCardiacSymptoms, noAcuteCardiac, stressCue, ettToken, stressEquivocal, stressNegative, stressNormal, stressPositive, stressNotDoneBefore, stressNotDoneAfter, stressDateGap, stressDateOther, stressDateLead, stressDate,
                   eventRx, eventLead, eventHistoryRx, eventCasePoint, eventAgent, eventManner, eventHistoryMark, eventYear,
                   eventOwnReaction, eventHistoryLead, eventAllergyReaction, eventReport, eventBaseline, eventConnector, eventDangling, PatientNote.takenMedicineRx, allergyAfterName,
                   sentenceBreak, ecgFiller, echoBefore, echoAfter, intubatedOrigin, notReintubated, historyLead, extubationDenied, extubationPlanned,
                   extubationNounPlanned, extubationDeferred, dispositionDenied, dispositionOwnPlan, dispositionPlanned]
        out += ecgRules.map(\.rx) + ecgRules.compactMap(\.notBefore)
        return out
    }

    // MARK: The full note on a tab

    /// A note read in the full-note sheet (a long paste, the pencil), routed for the tab it was opened from. On the
    /// Preoperative tab it is the note reader's reading as it is. On the Intraoperative tab each finding goes where the
    /// bar files it (labs to a new intraoperative set, drips to the case's infusions, lines placed in the OR); what
    /// belongs before the case (history, the exam, home medicines, the vital-sign baseline, the airway on arrival) is left
    /// out, and nothing goes to Other conditions.
    static func forTab(_ note: PatientNoteReading, tab: QuickAddTab, record: PatientRecord, now: Date = Date()) -> PatientNoteReading {
        guard tab == .intraop else { return note }
        let c = QuickContext(tab: .intraop, record: record, now: now, abbreviations: [], choices: [:], setID: UUID())
        var out = QuickOut()
        for f in note.findings where !inferred(f) {
            if case .procedure = f.change {
                out.add(f)
            } else {
                route(f, "", c, &out)
            }
        }
        var r = note
        r.findings = out.findings
        r.other = ""
        r.previous = ""
        r.ambiguous = note.ambiguous.filter { $0.id != PatientNote.roomAirQuestion }
        return r
    }

    // MARK: Chips

    /// The chips for a reading, in its order: a blood pressure's two halves are one chip, and so is the planned
    /// anesthetic. `dropped` (chip ids left out) decides what the others show: the running blood total counts only the
    /// chips left on, and the planned anesthetic goes in only with its procedure.
    static func chips(_ q: QuickAddReading, record r: PatientRecord, dropped: Set<String> = []) -> [QuickAddChip] {
        let sbp = q.findings.first { $0.id == "vital:sbp" }
        let dbp = q.findings.first { $0.id == "vital:dbp" }
        let plan = q.findings.filter { $0.id.hasPrefix(planPrefix) }
        var out: [QuickAddChip] = []
        for f in q.findings {
            if f.id == "vital:dbp", sbp != nil { continue }
            if f.id.hasPrefix(planPrefix) {
                guard f.id == plan.first?.id else { continue }
                let names = plan.compactMap { p -> String? in
                    guard case .anesthetic(let a) = p.change else { return nil }
                    return PatientCatalog.anesthetics.first(where: { $0.id == a })?.label
                }
                let value = names.joined(separator: " + ") + " (usual plan)"
                out.append(QuickAddChip(id: "plan-anesthetic|" + value, findings: plan, destination: "Anesthetic", value: value, status: .new,
                                        note: f.note))
                continue
            }
            if f.id == "vital:sbp", let d = dbp, case .vital(_, let s) = f.change, case .vital(_, let dv) = d.change {
                let a = PatientNote.status(f, in: r)
                let b = PatientNote.status(d, in: r)
                let status: PatientNoteStatus
                if case .recorded = a, case .recorded = b {
                    status = .recorded
                } else if r.vitals["sbp"] != nil || r.vitals["dbp"] != nil, a != .new || b != .new {
                    status = .replaces((r.vitals["sbp"].map { NumText.short($0) } ?? "–") + "/" + (r.vitals["dbp"].map { NumText.short($0) } ?? "–"))
                } else {
                    status = .new
                }
                let value = "BP " + NumText.short(s) + "/" + NumText.short(dv)
                out.append(QuickAddChip(id: "vital:bp|" + value, findings: [f, d], destination: "Vitals", value: value, status: status, note: nil))
                continue
            }
            let (destination, value) = describe(f, r)
            // An antibiotic dose's label carries the time ("now" is the minute it is read), so its chip is known by the finding.
            var keyed = f.id + "|" + value
            var isOptional = false
            switch f.change {
            case .antibioticDose, .heparinDose: keyed = f.id
            case .antibioticReminder: keyed = f.id; isOptional = true
            default: break
            }
            var chip = QuickAddChip(id: keyed, findings: [f], destination: destination, value: value,
                                    status: PatientNote.status(f, in: r), note: f.note)
            chip.offByDefault = isOptional
            if let lab = labMarks(f, r) {
                chip.marks = lab.marks
                chip.spokenValue = lab.spoken
            }
            out.append(chip)
        }
        func on(_ c: QuickAddChip) -> Bool { c.canAdd && !dropped.contains(c.id) }
        // The planned anesthetic goes in only with the procedure it comes from.
        if let i = out.firstIndex(where: { $0.id.hasPrefix("plan-anesthetic|") }),
           !out.contains(where: { c in c.findings.contains(where: { $0.id == "procedure" }) && on(c) }) {
            out[i].status = .conflicts("needs the procedure")
        }
        // The optional redose reminder belongs to its dose: with no course to turn on and its dose chip left out, it has nothing to start.
        for i in out.indices {
            guard case .antibioticReminder(let d) = out[i].findings[0].change, r.timers.course(d.drug) == nil else { continue }
            let doseOn = out.contains { c in
                if case .antibioticDose(let x) = c.findings[0].change { return x == d && on(c) }
                return false
            }
            if !doseOn { out[i].status = .conflicts("needs the dose") }
        }
        // Blood: the running total on the last chip left on for each product, so it is what the chips add.
        var keys: [String] = []
        for c in out { if let b = blood(c), !keys.contains(b.key) { keys.append(b.key) } }
        for k in keys {
            let kept = out.indices.filter { blood(out[$0])?.key == k && on(out[$0]) }
            let before = r.fluids[k] ?? 0
            // A total's chip says its total itself ("PRBC: total 2 units (was 1)"); it gets no second one.
            guard let last = kept.last, !isTotal(out[last]), before > 0 || kept.count > 1 else { continue }
            let total = kept.reduce(before) { $0 + (blood(out[$1])?.n ?? 0) }
            out[last].value += " (total " + NumText.short(total) + (millilitreKeys.contains(k) ? " mL" : "") + ")"
        }
        return out
    }

    private static func blood(_ c: QuickAddChip) -> (key: String, n: Double)? {
        guard c.findings.count == 1, case .blood(let k, let n) = c.findings[0].change else { return nil }
        return (k, n)
    }

    /// A chip that sets a case total ("PRBC: total 2 units"), not one that adds ("PRBC +2").
    private static func isTotal(_ c: QuickAddChip) -> Bool { blood(c) != nil && c.value.contains(": total ") }

    /// The chips that start OFF (1.12): the optional second choices. The bar adds these to the chips it leaves out when it first shows
    /// them; a tap then puts one on, and `changes` files only what is on.
    static func offByDefault(_ chips: [QuickAddChip]) -> Set<String> {
        Set(chips.filter(\.offByDefault).map(\.id))
    }

    /// The changes of the chips to file: those not dropped, that can be added.
    static func changes(_ chips: [QuickAddChip], dropped: Set<String> = []) -> [PatientNoteChange] {
        chips.filter { $0.canAdd && !dropped.contains($0.id) }.flatMap { $0.findings.map(\.change) }
    }

    private static let destinations: [String: String] = [
        PatientNote.Part.patient: "Patient", PatientNote.Part.procedure: "Procedure", PatientNote.Part.vitals: "Vitals",
        PatientNote.Part.history: "History", PatientNote.Part.meds: "Meds", PatientNote.Part.anesthesia: "Anesthesia history",
        PatientNote.Part.intake: "NPO", PatientNote.Part.labs: "Labs", PatientNote.Part.assessment: "Assessment",
        PatientNote.Part.airway: "Airway", PatientNote.Part.devices: "Lines", PatientNote.Part.support: "Support", intraop: "Intraop",
    ]
    private static let labelPrefixes = ["Infusion: ", "Procedure: ", "Allergies: ", "Planned anesthetic: ", "Timing: ", "Cardiac symptom: ",
                                        "Acute cardiac condition: "]

    private static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// Where a finding goes and what it writes, for its chip.
    private static func describe(_ f: PatientNoteFinding, _ r: PatientRecord) -> (String, String) {
        let destination = destinations[f.section] ?? f.section
        switch f.change {
        case .vital(let k, let v):
            let names = ["hr": "HR ", "spo2": "SpO₂ ", "rr": "RR ", "temp": "T "]
            let units = ["spo2": "%", "temp": " °C"]
            return (destination, (names[k] ?? k + " ") + NumText.short(v) + (units[k] ?? ""))
        case .lab(let k, let v):
            return (destination, labText(k, v, sex: r.sex))
        case .intraopLabs(let set):
            let keys = IntraopLabs.keys.filter { set.values[$0] != nil }
            return (destination, keys.compactMap { k in set.values[k].map { labText(k, $0, sex: r.sex) } }.joined(separator: ", "))
        case .blood:
            // The total goes on in chips(), from the chips left on.
            return (destination, f.label)
        case .infusion(let drug, let rate), .intraopInfusion(let drug, let rate):
            let unit = rate.contains(where: { $0.isLetter })
            return (f.section == PatientNote.Part.meds ? "Infusions" : destination,
                    capitalized(drug) + (rate.isEmpty ? "" : " " + rate) + (rate.isEmpty || unit ? "" : " (no unit)"))
        case .procedure(let p):
            let items = PlannedProcedure.parse(p).map(\.text).filter { !$0.isEmpty }
            return (destination, items.isEmpty ? p : items.joined(separator: " + "))
        case .nkda:
            return ("Allergies", "NKDA")
        case .allergies(let a):
            return ("Allergies", a)
        case .devices(let ds):
            return (destination, f.label + (ds.allSatisfy(\.placedIntraop) && !ds.isEmpty ? " (placed in the OR)" : ""))
        // 1.11 (P1-12): each new rule names its own place on the chip.
        case .ecg(let finding):
            return ("ECG", finding)
        case .airwayAtEnd(let id):
            return ("Handoff", id == "intubated" ? "Remains intubated" : (PatientCatalog.airwayAtEnd.first { $0.id == id }?.label ?? capitalized(id)))
        case .disposition(let d):
            return ("Disposition", d)
        case .cardiacAnswer(let key, let answer):
            return ("Cardiac", (answer ? "Has " : "No ") + (key == "symptoms" ? "symptoms" : "acute conditions"))
        case .stressTest(let t):
            return ("Workup", stressText(t))
        case .event(let t):
            return ("Event", capitalized(t))
        // 1.12 (note 7): as the echo's summary says it ("Severe AS", "Trivial TR").
        case .echoValve(let valve, let lesion, let g):
            return ("Echo", g.label + " " + valve.prefix(1).uppercased() + (lesion == "stenosis" ? "S" : "R"))
        // 1.12 follow-up (Ben, Nov 18): the study and what it says ("Echo · EF 35%", "LHC · LAD 90%").
        case .cardio(let c):
            return (c.study.destination, CardioText.valueText(c))
        default:
            var label = f.label
            for p in labelPrefixes where label.hasPrefix(p) { label = String(label.dropFirst(p.count)) }
            return (destination, capitalized(label))
        }
    }
}

// MARK: - The intraoperative airway fields

extension PatientRecord {
    /// The intraoperative airway course by QuickAdd.airwayFields' names; nil when not recorded. An intubation chosen with
    /// no ease yet (PatientAirway.placed, 1.10) is no ease recorded, so "easy intubation" is new, not "replaces placed".
    func intraopAirway(_ key: String) -> String? {
        switch key {
        case "mask": return mask
        // A Han grade (retired in 1.10) files a difficult mask with the grade in its note: recorded when the note says
        // that grade; an "easy" or "none" mask is what it replaces.
        case "maskGrade":
            guard let m = mask else { return nil }
            guard m == "difficult" else { return m }
            return (1...4).first { maskNote.range(of: "Han grade \($0)", options: .caseInsensitive) != nil }.map { String($0) }
        case "intubation": return intubation == PatientAirway.placed ? nil : intubation
        case "device": return airwayDevice
        case "grade": return laryngoscopyGrade
        case "attempts": return attempts.map { String($0) }
        case "tube": return tube.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : tube
        default: return nil
        }
    }

    mutating func setIntraopAirway(_ key: String, _ value: String) {
        switch key {
        case "mask": mask = value
        case "maskGrade":
            // The grade is not kept (retired in 1.10): what a 3 or 4 says is, as a difficult mask with the grade in its note.
            guard let g = Int(value), (3...4).contains(g) else { break }
            mask = "difficult"
            maskNote = PatientAirway.noteWithHan(g, maskNote)
        case "intubation": intubation = value
        case "device": airwayDevice = value
        case "grade": laryngoscopyGrade = value
        case "attempts": attempts = Int(value)
        case "tube": tube = value
        default: break
        }
    }
}
