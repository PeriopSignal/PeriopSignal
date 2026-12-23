import SwiftUI

/// The editors behind My Patient's cards.
enum PatientEditor: Hashable {
    case details, procedure, demographics, history, system(String), medications, assessment, airway, intraop, plan
    /// One part of the intraoperative record: "airway", "lines", "regional", "infusions", "fluids", "labs", "meds", "events",
    /// "echo", "considerations".
    case intraopPart(String)
    /// The Studies: "ecg", "echo" (preoperative), "lhc", "rhc", "tee", "carotid", "radial", "pft"; and the surgical history.
    case workup(String)
    /// The lines and devices on the diagram: "preop" (on arrival), "support" (mechanical support), "intraop".
    case devices(String)

    var title: String {
        switch self {
        case .details: return "Patient"
        case .procedure: return "Procedure"
        case .demographics: return "Demographics"
        case .history: return "History"
        case .system(let id): return PatientCatalog.allSystems.first { $0.id == id }?.name ?? "System"
        case .medications: return "Medications & Allergies"
        case .assessment: return "Assessment"
        case .airway: return "Airway"
        case .intraop: return "Intraop"
        case .plan: return "Plan"
        case .intraopPart(let id): return PatientEditor.intraopParts.first { $0.id == id }?.title ?? "Intraop"
        case .workup(let id): return PatientEditor.workups.first { $0.id == id }?.title ?? "Workup"
        case .devices(let p): return p == "support" ? "Mechanical Support" : "Lines & Devices"
        }
    }

    var icon: String {
        switch self {
        case .details: return "person"
        case .procedure: return "scissors"
        case .demographics: return "person"
        case .history: return "list.bullet.clipboard"
        case .system(let id): return PatientCatalog.allSystems.first { $0.id == id }?.icon ?? "circle"
        case .medications: return "pills"
        case .assessment: return "gauge.with.dots.needle.33percent"
        case .airway: return "mouth"
        case .intraop: return "waveform.path.ecg.rectangle"
        case .plan: return "arrow.right.circle"
        case .intraopPart(let id): return PatientEditor.intraopParts.first { $0.id == id }?.icon ?? "waveform.path.ecg.rectangle"
        case .workup(let id): return PatientEditor.workups.first { $0.id == id }?.icon ?? "waveform.path.ecg"
        case .devices(let p): return p == "support" ? "heart.circle" : "figure.stand"
        }
    }

    /// The compact quick-add bar at the top of the page (1.8.1): the intraoperative pages read the line as the
    /// Intraoperative tab does (drips to the case's infusions, blood, fluids, the airway course); the others as the
    /// Preoperative tab.
    var quickAddPlace: QuickAddPlace {
        switch self {
        case .intraop, .intraopPart: return .editor(intraop: true)
        case .devices(let p): return .editor(intraop: p == "intraop")
        // 1.10: what is typed on Past Surgical History is a past operation, never the planned procedure.
        // (and on Previous Intrathoracic Surgery, whose operations are Past surgical history entries).
        case .workup("surgeries"), .workup("intrathoracic"): return .pastSurgery
        default: return .editor(intraop: false)
        }
    }

    /// The study this page is the page of (1.12 follow-up, Ben, Nov 18): what is typed in its bar is that study's, with no cue.
    var cardioStudy: CardioStudy? {
        guard case .workup(let id) = self else { return nil }
        switch id {
        case "echo": return .echo
        case "lhc": return .lhc
        case "rhc": return .rhc
        case "pft": return .pft
        case "cxr": return .cxr
        case "carotid": return .carotid
        case "radial": return .radial
        default: return nil
        }
    }

    /// The bar's example: the place's, and on Previous Intrathoracic Surgery operations that opened the chest.
    var quickAddPlaceholder: String {
        self == .workup("intrathoracic") ? QuickAdd.intrathoracicPlaceholder : QuickAdd.placeholder(quickAddPlace)
    }

    static let intraopParts: [(id: String, title: String, icon: String)] = [
        ("airway", "Airway", "mouth"), ("lines", "Lines", "syringe"), ("regional", "Regional & Neuraxial", "figure.flexibility"),
        ("infusions", "Infusions", "ivfluid.bag"), ("fluids", "Fluids & Blood", "drop"), ("labs", "Labs", "testtube.2"),
        ("meds", "Medications & Interventions", "pills"), ("events", "Events", "exclamationmark.triangle"),
        ("echo", "Echo Findings", "waveform.path.ecg.rectangle"), ("considerations", "Major Considerations", "exclamationmark.bubble"),
    ]
    static let workups: [(id: String, title: String, icon: String)] = [
        ("surgeries", "Past Surgical History", "scissors"), ("ecg", "ECG", "waveform.path.ecg"), ("echo", "Echo Findings", "heart.text.square"),
        ("lhc", "Left Heart Catheterization", "heart"), ("rhc", "Right Heart Catheterization", "heart.circle"), ("intrathoracic", "Previous Intrathoracic Surgery", "lungs"),
        ("anesthetic", "Anesthetic Complications", "exclamationmark.shield"), ("labs", "Labs", "testtube.2"),
        ("tee", "TEE Screen", "exclamationmark.triangle"), ("carotid", "Carotid Ultrasound", "waveform.path"),
        ("radial", "Radial Artery Ultrasound", "hand.raised"), ("pft", "Pulmonary Function Tests", "lungs"),
        // 1.9: the code status plan and POLST, behind a small link on the Preprocedure tab's Demographics box.
        ("codestatus", "Code Status", "exclamationmark.shield"),
        // 1.11 (Ben's note 4): the preprocedure stress test, a chip of the cardiac workup.
        ("stress", "Stress Test", "figure.run"),
        // 1.12 (Ben's note 11): the preprocedure chest X-ray, beside the ECG, echo and stress test.
        ("cxr", "Chest X-ray", "photo"),
    ]
}

struct PatientEditorView: View {
    @Environment(PatientStore.self) var patient
    @Environment(ReferenceStore.self) var refs
    var editor: PatientEditor
    var onOpenRoute: (String) -> Void
    /// Home Screen–style editing of this page's lists (procedures, operations, infusions): long-press to wobble.
    @State var wobbling = false
    /// The number field typing, by its id in `numberOrder`: Previous and Next on the keyboard move it.
    @FocusState private var numberFocus: String?
    /// The grey shield's "No patient identifiers" explanation is open.
    @State private var showIdentifiers = false

    var r: PatientRecord { patient.record }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Type-to-fill on every page (1.8.1): the same bar as the tabs', compact, filling the whole record.
                    QuickAddBar(place: editor.quickAddPlace, placeholder: editor.quickAddPlaceholder, study: editor.cardioStudy)
                    switch editor {
                    case .details: details
                    case .procedure: procedureEditor
                    case .demographics: demographicsEditor
                    case .history: history
                    case .system(let id): system(id)
                    case .medications: medications
                    case .assessment: assessment
                    case .airway: airway
                    case .intraop: intraop
                    case .plan: plan
                    case .intraopPart(let id): intraopPart(id)
                    case .workup(let id): workup(id)
                    case .devices(let p): PatientDevicesEditor(phase: p == "intraop" ? .intraop : .preop, supportOnly: p == "support")
                    }
                    DoneFooter().padding(.top, 4).id("done")
                }
                .padding(.horizontal, 20)
                .readableWidth()
                .padding(.top, 6)
                .padding(.bottom, 40)
            }
            .onAppear {
                #if DEBUG
                // Screenshot runs: -ps.patient.scroll cardiac | mask scrolls to that group; -ps.patient.focus main.k
                // starts typing in that number field (the keyboard's Previous / Next / Done).
                let a = LaunchSeed.string("ps.patient.scroll")
                if !a.isEmpty {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { proxy.scrollTo(a, anchor: .top) }
                }
                // -ps.patient.addproc "TKA" adds that procedure on the Procedure page (a sided one without its side).
                let add = LaunchSeed.string("ps.patient.addproc")
                if editor == .procedure, !add.isEmpty, !patient.record.procedures.contains(where: \.needsSide) {
                    patient.update(discrete: true) { $0.setProcedures($0.procedures + PlannedProcedure.parse(add)) }
                }
                let f = LaunchSeed.string("ps.patient.focus")
                if !f.isEmpty {
                    // Again, from scratch, in case a slow launch's push dropped it while the focus still reads as set
                    // (runs 209 and 210: 177, then 171, without the keyboard).
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { numberFocus = f }
                    for delay in [2.8, 4.4] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            numberFocus = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { numberFocus = f }
                        }
                    }
                }
                #endif
            }
        }
        .background(FeedBackground())
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(editor.title)
        .navigationBarTitleDisplayMode(.inline)
        // 1.12 (note 10): the open case's label, small and read-only, under the title.
        .patientCaseCaption(editor.title)
        .alert("No patient identifiers", isPresented: $showIdentifiers) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(NoIdentifiersBanner.warning)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                // In a run of number fields (labs, vitals): Previous and Next, in screen order, keep the number pad up.
                if let i = numberFocus.flatMap({ numberOrder.firstIndex(of: $0) }) {
                    Button { moveFocus(i - 1) } label: {
                        HStack(spacing: 3) { Image(systemName: "chevron.up"); Text("Previous") }
                    }
                    .disabled(i == 0)
                    .accessibilityLabel("Previous field")
                        .tint(PS.action)
                    Button { moveFocus(i + 1) } label: {
                        HStack(spacing: 3) { Image(systemName: "chevron.down"); Text("Next") }
                    }
                    .disabled(i + 1 >= numberOrder.count)
                    .accessibilityLabel("Next field")
                        .tint(PS.action)
                }
                Spacer()
                Button("Done") { numberFocus = nil; Keyboard.dismiss() }
                    .fontWeight(.semibold)
                    .tint(PS.action)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                PatientUndoButton()
                // Where the age and the like are typed: the grey "No patient identifiers" shield.
                if editor == .details || editor == .demographics { NoIdentifiersShield(isPresented: $showIdentifiers) }
                if wobbling {
                    Button("Done") { Haptics.light(); withAnimation(.snappy) { wobbling = false } }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: Number fields in order

    /// The number fields that Previous and Next walk on this page, in screen order.
    var numberOrder: [String] {
        switch editor {
        case .details, .demographics: return ["age", "height", "weight"] + PatientCatalog.vitals.map { "vital." + $0.id }
        case .workup("labs"): return labFieldOrder
        case .intraop, .intraopPart("labs"): return IntraopLabsEditor.fieldOrder(r)
        default: return []
        }
    }

    func chain(_ id: String) -> PatientFieldChain { PatientFieldChain(focus: $numberFocus, id: id) }

    private func moveFocus(_ i: Int) {
        let order = numberOrder
        guard order.indices.contains(i) else { return }
        numberFocus = order[i]
    }

    // MARK: Bindings

    func bind<T>(_ kp: WritableKeyPath<PatientRecord, T>) -> Binding<T> {
        Binding(get: { patient.record[keyPath: kp] }, set: { v in patient.update { $0[keyPath: kp] = v } })
    }

    func entry(_ kp: WritableKeyPath<PatientRecord, [String: Double]>, _ key: String) -> Binding<Double?> {
        Binding(get: { patient.record[keyPath: kp][key] }, set: { v in patient.update { $0[keyPath: kp][key] = v } })
    }

    func note(_ key: String) -> Binding<String> {
        Binding(get: { patient.record.systemNotes[key] ?? "" }, set: { v in patient.update { $0.systemNotes[key] = v.isEmpty ? nil : v } })
    }

    var sexChoice: Binding<String?> {
        Binding(get: { patient.record.sex?.rawValue }, set: { v in patient.update { $0.sex = v.flatMap { PatientSex(rawValue: $0) } } })
    }

    var urgencyChoice: Binding<String?> {
        Binding(get: { patient.record.urgency?.rawValue }, set: { v in patient.update { $0.urgency = v.flatMap { PatientUrgency(rawValue: $0) } } })
    }

    func line(_ text: String) -> some View {
        Text(text).font(PS.sys(size: 12.5)).foregroundStyle(PS.fg3).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
    }

    /// A titled list of recommendations, each on its own line.
    func adviceList(_ title: String, _ items: [String], tint: Color) -> some View {
        PatientAdviceList(title: title, items: items, tint: tint)
    }

    func toggleRow(_ title: String, _ detail: String?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: Binding(get: { isOn.wrappedValue }, set: { v in patient.markDiscrete(); isOn.wrappedValue = v })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PS.sys(size: 14.5, weight: .medium)).foregroundStyle(PS.fg)
                if let detail { Text(detail).font(PS.sys(size: 12)).foregroundStyle(PS.fg3).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .tint(PS.action)
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    /// `marks`: parts of `detail` to show in bold red (1.12: an out-of-range lab value, which has no H or L beside it); a row
    /// that has any is not cut short.
    func linkRow(_ title: String, _ detail: String, icon: String, alert: Bool = false, marks: [String] = [], value: PatientEditor) -> some View {
        NavigationLink(value: value) {
            HStack(spacing: 12) {
                // The icon is the action colour, except one that warns (the TEE screen's contraindication triangle).
                Image(systemName: icon).font(PS.sys(size: 15, weight: .semibold)).foregroundStyle(alert ? PS.red : PS.action).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(PS.sys(size: 15, weight: .semibold)).foregroundStyle(PS.fg)
                    Text(marks.isEmpty ? AttributedString(detail) : markedString(detail, marks: marks, size: 12.5))
                        .font(PS.sys(size: 12.5)).foregroundStyle(PS.fg3).lineLimit(marks.isEmpty ? 2 : nil)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(PS.sys(size: 12, weight: .semibold)).foregroundStyle(PS.fg3)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func toolButton(_ title: String, route: String) -> some View {
        Button { onOpenRoute(route) } label: { Label(title, systemImage: "arrow.right.circle") }
            .buttonStyle(GhostButtonStyle())
    }

    // MARK: Patient

    @ViewBuilder private var details: some View {
        PatientGroup(title: "Patient", note: bodySizeNote) {
            PatientNumberField(label: "Age", unit: PatientRecord.ageFieldUnit(r.ageYears), value: bind(\.ageYears), chain: chain("age"))
            Hairline().padding(.leading, 14)
            PatientChipRow(label: "Sex") { PatientChoice(options: [(id: "male", label: "Male"), (id: "female", label: "Female")], selection: sexChoice) }
            Hairline().padding(.leading, 14)
            PatientNumberField(label: "Height", unit: "cm", value: bind(\.heightCm), chain: chain("height"))
            Hairline().padding(.leading, 14)
            PatientNumberField(label: "Weight", unit: "kg", value: bind(\.weightKg), chain: chain("weight"))
            let size = PatientSummary.bodyLine(r)
            if r.bmi != nil {
                Text(size).font(PS.sys(size: 13, weight: .medium)).foregroundStyle(PS.fg2)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PS.surface2.opacity(0.5))
            }
        }
        PatientGroup(title: "Procedure", note: urgencyNote) {
            PatientTextField(label: "Procedure", prompt: "e.g. laparoscopic colectomy", text: bind(\.procedure))
            PatientChipRow(label: "Urgency") { UrgencyChips() }
            PatientChipRow(label: "Planned anesthetic") { AnestheticChips() }
            Hairline().padding(.leading, 14)
            toggleRow("High-risk surgery", "Intraperitoneal, intrathoracic or suprainguinal vascular (RCRI)", bind(\.highRiskSurgery))
            PatientChipRow(label: "Incision (ARISCAT)") { IncisionChips() }
            PatientChipRow(label: "Expected duration (ARISCAT)") { DurationChips() }
        }
        PatientGroup(title: "Vital signs") {
            ForEach(Array(PatientCatalog.vitals.enumerated()), id: \.element.id) { i, v in
                PatientNumberField(label: v.label, unit: v.unit, value: entry(\.vitals, v.id), chain: chain("vital." + v.id))
                if i < PatientCatalog.vitals.count - 1 { Hairline().padding(.leading, 14) }
            }
        }
    }

    // MARK: History

    @ViewBuilder private var history: some View {
        PatientGroup(title: nil) {
            toggleRow("No significant medical history", "Lets the tab suggest ASA I when nothing else is recorded", bind(\.noHistory))
        }
        PatientGroup(title: "Problems by system", note: "Tap a system to add its common problems; anything else goes under Other conditions.") {
            let systems = PatientCatalog.systems(for: r)
            ForEach(Array(systems.enumerated()), id: \.element.id) { i, s in
                // The expanding pages' words are lowercase for the summary; the row reads as a sentence. The two closing
                // fields (Other [system] disorders, Other details) follow, as on the summary (1.9).
                let typed = [r.systemOther[s.id], r.systemNotes[s.id]].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let picked = (HistorySections.items(s, r) + typed).enumerated().map { $0.offset == 0 ? $0.element.prefix(1).uppercased() + $0.element.dropFirst() : $0.element }
                linkRow(s.name, picked.isEmpty ? "None recorded" : picked.joined(separator: "; "), icon: s.icon, value: .system(s.id))
                if i < systems.count - 1 { Hairline().padding(.leading, 50) }
            }
        }
        PatientGroup(title: nil) {
            PatientTextField(label: "Other conditions", prompt: "Anything not in the lists above, e.g. hereditary angioedema", text: bind(\.otherHistory))
        }
        PatientGroup(title: nil) {
            linkRow("Past surgical history", r.surgeries.isEmpty ? "Add operations, with a date (the day is optional)" : r.capitalized.surgeriesNewestFirst.map(\.text).joined(separator: "; "), icon: r.surgeries.isEmpty ? "plus.circle" : "scissors", value: .workup("surgeries"))
            Hairline().padding(.leading, 50)
            linkRow("Medications & allergies", medsSummary, icon: "pills", value: .medications)
            Hairline().padding(.leading, 50)
            linkRow("Anesthetic complications", PatientSummary.anestheticComplications(r)?.text ?? "None recorded; tap to add", icon: r.anesthesiaHistory.isEmpty && r.anesthesiaNotes.isEmpty ? "plus.circle" : "exclamationmark.shield", value: .workup("anesthetic"))
        }
        PatientGroup(title: "Last intake", note: "Set time starts at midnight, the usual nothing-by-mouth instruction; change it to what the patient reports. The ASA fasting guidance is under Reference.") {
            intakeRow("Solids", bind(\.lastSolids))
            Hairline().padding(.leading, 14)
            intakeRow("Clear fluids", bind(\.lastClears))
        }
        PatientGroup(title: nil) {
            let labs = PatientSummary.labsLine(r.capitalized)
            linkRow("Labs", labs?.text ?? "Add labs: CBC, chemistry, coagulation; cardiac, liver (MELD & CTP), thyroid", icon: labs == nil ? "plus.circle" : "testtube.2",
                    marks: labs?.marks ?? [], value: .workup("labs"))
            if let liver = PatientSummary.liverLine(r) {
                Hairline().padding(.leading, 50)
                linkRow("Liver (MELD & CTP)", liver.text, icon: "cross.case", value: .workup("labs"))
            }
        }
    }

    var medsSummary: String { PatientHistoryRows.medsSummary(r) }

    func intakeRow(_ title: String, _ date: Binding<Date?>) -> some View {
        PatientIntakeRow(title: title, date: date)
    }

    @ViewBuilder private func system(_ id: String) -> some View {
        if let s = PatientCatalog.allSystems.first(where: { $0.id == id }) {
            if HistorySections.sections(s.id) != nil {
                // Every system but Pediatric (1.9; Cardiovascular and Respiratory since 1.8.1): expanding sections.
                // Smoking is the first item of Smoking & Substances (1.9), not a group above it. Cardiovascular ends
                // with its studies, the same editors and data as Assessment.
                PatientHistorySectionsView(system: s)
                if s.id == "cv" { cvStudies }
            } else {
                PatientGroup(title: s.name, note: PatientCatalog.systemNote(s)) {
                    PatientChipRow(label: nil) {
                        PatientChips(options: s.problems.map(problemFlag), selection: bind(\.problems))
                    }
                    PatientTextField(label: "Details", prompt: "Severity, dates, devices, the last echo or stress test", text: note(s.id))
                }
            }
        }
    }

    /// The cardiac studies, as Assessment's Studies list them (ECG, echo, left and right heart cath).
    @ViewBuilder private var cvStudies: some View {
        PatientGroup(title: "Studies") {
            linkRow("ECG", PatientSummary.ecgText(r) ?? "Add findings", icon: r.ecg.isEmpty && r.ecgNotes.isEmpty ? "plus.circle" : "waveform.path.ecg", value: .workup("ecg"))
            Hairline().padding(.leading, 50)
            linkRow("Echo", r.echoFindings.isEmpty ? "Add findings" : r.capitalized.echoFindings.summary, icon: r.echoFindings.isEmpty ? "plus.circle" : "heart.text.square", value: .workup("echo"))
            Hairline().padding(.leading, 50)
            linkRow("Left heart cath", r.lhc.isEmpty ? "Add dominance and stenoses" : r.capitalized.lhc.summary, icon: r.lhc.isEmpty ? "plus.circle" : "heart", value: .workup("lhc"))
            Hairline().padding(.leading, 50)
            linkRow("Right heart cath", PatientSummary.rhcText(r) ?? "Add pressures and cardiac output", icon: r.rhc.isEmpty ? "plus.circle" : "heart.circle", value: .workup("rhc"))
        }
        .id("cvstudies")
    }

    func problemFlag(_ p: PatientProblem) -> PatientFlag {
        PatientFlag(p.id, p.label, PatientRules.asaLevel(p, r).map { "ASA " + PatientRules.roman($0) + (p.asa == nil && !r.isChild ? " by definition" : " example") })
    }

    @ViewBuilder private var medications: some View {
        // 1.9: the medication and allergy lists (PatientMedicationViews.swift); the Preprocedure tab's own boxes come with
        // the reorganized tab.
        PatientGroup(title: "Allergies") { AllergiesBox() }
            .id("allergies")
        // 1.12 (Ben's note 16): one box for the home medications and the drips running before the case.
        PatientGroup(title: CurrentMedicationsBox.title, note: CurrentMedicationsBox.note) { CurrentMedicationsBox() }
            .id("homemeds")
        PatientGroup(title: "Flagged medications") { FlaggedMedicationsChips() }
            .id("flagged")
        let notes = PatientPreop.beforeSurgery(r)
        if !notes.isEmpty {
            PatientGroup(title: "Before surgery", note: "2024 AHA/ACC perioperative guideline, with the class of each recommendation.") {
                PatientBeforeSurgeryRows(notes: notes)
            }
        }
        if r.medFlags.contains("anticoagulant") || r.medFlags.contains("p2y12") {
            toolButton("Anticoagulant timing for blocks (ASRA)", route: "neuraxial")
        }
        if r.medFlags.contains("glp1") {
            toolButton("Fasting check", route: "fasting")
        }
    }

    // MARK: Assessment

    @ViewBuilder private var assessment: some View {
        // One ⓘ on the group title holds what used to be the card's own "Explanation & Evidence" rows too (1.8.1).
        PatientGroup(title: "ASA physical status", note: asaNote) {
            PatientAsaContent()
        }
        PatientCodeStatusGroup()
        PatientGroup(title: "Functional capacity", note: PatientFunctional.metsNote) {
            PatientFunctionalContent()
        }
        // The guideline is for adults (2024 AHA/ACC §1.4, p e355): under 18 the symptoms and acute conditions are still
        // recorded, without the stepwise evaluation or its advice, as in the H&P (PatientSummary).
        PatientGroup(title: "Cardiac evaluation", note: PatientFunctional.evaluationNote(r)) {
            PatientCardiacEvaluationContent()
        }
        .id("cardiac")
        studiesGroup
        PatientGroup(title: "Risk scores & checks") {
            let prompts = PatientRules.prompts(r) + PatientTEE.prompts(r)
            PatientPromptRows(prompts: prompts, onOpen: onOpenRoute)
            if prompts.isEmpty {
                line("Add the age to see the adult scores.").padding(14)
            }
        }
    }

    /// The ASA card's explanations, for its title's ⓘ (PatientPreop.asaNote, shared with the Preprocedure tab).
    var asaNote: String { PatientPreop.asaNote(r) }

    /// The tests on file: the cardiac studies (unchanged from the cardiac evaluation, in its order), then the carotid
    /// and radial artery ultrasound and the pulmonary function tests.
    @ViewBuilder private var studiesGroup: some View {
        PatientGroup(title: "Studies") {
            linkRow("ECG", PatientSummary.ecgText(r) ?? "Add findings", icon: r.ecg.isEmpty && r.ecgNotes.isEmpty ? "plus.circle" : "waveform.path.ecg", value: .workup("ecg"))
            Hairline().padding(.leading, 50)
            linkRow("Echo", r.echoFindings.isEmpty ? "Add findings" : r.capitalized.echoFindings.summary, icon: r.echoFindings.isEmpty ? "plus.circle" : "heart.text.square", value: .workup("echo"))
            Hairline().padding(.leading, 50)
            teeLinkRow
            Hairline().padding(.leading, 50)
            linkRow("Left heart cath", r.lhc.isEmpty ? "Add dominance and stenoses" : r.capitalized.lhc.summary, icon: r.lhc.isEmpty ? "plus.circle" : "heart", value: .workup("lhc"))
            Hairline().padding(.leading, 50)
            linkRow("Right heart cath", PatientSummary.rhcText(r) ?? "Add pressures and cardiac output", icon: r.rhc.isEmpty ? "plus.circle" : "heart.circle", value: .workup("rhc"))
            Hairline().padding(.leading, 50)
            linkRow("Carotid ultrasound", r.carotid.isEmpty ? "Add findings" : r.capitalized.carotid.summary, icon: r.carotid.isEmpty ? "plus.circle" : "waveform.path", value: .workup("carotid"))
            Hairline().padding(.leading, 50)
            linkRow("Radial artery ultrasound", r.radial.isEmpty ? "Add findings" : r.capitalized.radial.summary, icon: r.radial.isEmpty ? "plus.circle" : "hand.raised", value: .workup("radial"))
            Hairline().padding(.leading, 50)
            linkRow("Pulmonary function tests", r.pft.isEmpty ? "Add results" : r.capitalized.pft.summary(copd: r.has("copd")), icon: r.pft.isEmpty ? "plus.circle" : "lungs", value: .workup("pft"))
        }
        .id("studies")
    }

    // MARK: Airway and exam

    @ViewBuilder private var airway: some View {
        currentAirwayGroup
        if r.arrivesWithAirway {
            // Why there is no exam here: behind the group title's ⓘ (1.8.1), not on a row between the cards.
            PatientGroup(title: "Airway notes", note: "With an ETT or a tracheostomy in place, the airway examination and the intraoperative airway course are not asked; record the previous intubation grade under Airway notes if you know it.") {
                PatientTextField(label: "Airway notes", prompt: "Previous intubation grade, how the ETT was placed, plan for extubation", text: bind(\.airwayNotes))
            }
        } else {
            airwayExam
        }
        if !r.examNotes.isEmpty {
            PatientGroup(title: "Examination") {
                PatientTextField(label: "Heart, lungs & other findings", prompt: "e.g. regular rhythm, no murmur; clear lungs", text: bind(\.examNotes))
            }
        }
    }

    @ViewBuilder private var airwayExam: some View {
        PatientGroup(title: nil) {
            PatientPresetRow(title: "Exam normal", caption: PatientAirway.normalExamCaption, applied: PatientAirway.isNormalExam(r)) {
                patient.update(discrete: true) { PatientAirway.applyNormalExam(&$0) }
            }
            if r.airwayExamReviewed {
                Hairline().padding(.leading, 14)
                toggleRow("Exam reviewed", "Mouth opening, thyromental distance and neck movement read as normal unless a sign below says otherwise", bind(\.airwayExamReviewed))
            }
        }
        .id("examnormal")
        PatientGroup(title: "Mallampati", note: PatientFunctional.mallampatiHow) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(1...4, id: \.self) { m in
                    let on = r.mallampati == m
                    Button {
                        Haptics.light()
                        patient.update(discrete: true) { $0.mallampati = on ? nil : m }
                    } label: {
                        VStack(spacing: 6) {
                            MallampatiDrawing(mclass: m).frame(maxWidth: 120)
                            Text("Class " + PatientRules.roman(m)).font(PS.sys(size: 14, weight: .semibold)).foregroundStyle(PS.fg)
                            Text(PatientAirway.mallampati(m)).font(PS.sys(size: 11.5)).foregroundStyle(PS.fg3).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .background(on ? PS.action.opacity(0.14) : PS.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? PS.action : Color.clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(12)
        }
        PatientGroup(title: "Difficult-airway signs") {
            PatientChipRow(label: nil) { PatientChips(options: PatientAirway.signs, selection: bind(\.airwaySigns)) }
            PatientTextField(label: "Teeth", prompt: "Loose, capped, dentures", text: bind(\.dentition))
            PatientTextField(label: "Airway notes", prompt: "Previous intubation notes, plan", text: bind(\.airwayNotes))
        }
        let predictors = PatientRules.airwayPredictors(r)
        let mask = PatientAirway.maskRisk(r)
        if !mask.isEmpty {
            PatientGroup(title: "Mask ventilation", note: "Langeron O, et al. Anesthesiology 2000 (difficult); Kheterpal S, et al. Anesthesiology 2009 (impossible).") {
                ForEach(Array(mask.enumerated()), id: \.offset) { i, m in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: m.alert ? "exclamationmark.triangle.fill" : "circle")
                            .font(PS.sys(size: 12, weight: .semibold))
                            .foregroundStyle(m.alert ? PS.red : PS.fg3)
                        Text(m.text).font(PS.sys(size: 13.5)).foregroundStyle(m.alert ? PS.fg : PS.fg2).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    if i < mask.count - 1 { Hairline().padding(.leading, 14) }
                }
            }
            .id("mask")
        }
        if !predictors.isEmpty {
            PatientInfoLine(text: "Recorded predictors: " + predictors.joined(separator: "; ") + ".",
                            info: "The ASA's 2022 guideline finds no single sign consistently more predictive than another.")
            toolButton("Open the airway guide", route: "airway")
        }
    }

    // MARK: Intraop

    @ViewBuilder private var intraop: some View {
        ForEach(PatientEditor.intraopParts, id: \.id) { part in intraopPart(part.id) }
    }

    @ViewBuilder func intraopPart(_ id: String) -> some View {
        switch id {
        case "airway": intraopAirway
        case "lines": intraopLines
        case "regional": intraopRegional
        case "infusions": intraopInfusions
        case "fluids": intraopFluids
        case "meds": intraopMeds
        case "events": intraopEvents
        case "echo": intraopEcho
        case "labs": IntraopLabsEditor(focus: $numberFocus)
        case "considerations": IntraopConsiderationsEditor()
        default: EmptyView()
        }
    }

    /// 1.10: the Airway Course as the Intraoperative tab shows it (IntraopAirwayCourse): mask ventilation, then
    /// Intubation or LMA with the device, the view and the tube; no Han grade, no difficult-airway follow-up.
    @ViewBuilder private var intraopAirway: some View {
        IntraopAirwayCourse()
    }

    @ViewBuilder private var intraopLines: some View {
        // A planned radial artery harvest and subclavian steal: where the lines and the cuff go, and any already on the
        // harvest arm (PatientStudies).
        studyCautions(PatientStudies.cautions(r).filter { $0.id.hasPrefix("harvest") || $0.id.hasPrefix("vertebral") })
        PatientDevicesEditor(phase: .intraop)
        if !r.lines.isEmpty { legacyLines }
    }

    /// Lines entered before the diagram (normally moved into devices when the patient opens).
    @ViewBuilder private var legacyLines: some View {
        PatientGroup(title: "Lines") {
            ForEach(r.lines) { l in
                lineEditor(l)
                Hairline().padding(.leading, 14)
            }
            Button { patient.update(discrete: true) { $0.lines.append(PatientLine()) } } label: { Label("Add line", systemImage: "plus.circle") }
                .font(PS.sys(size: 14, weight: .semibold)).buttonStyle(.borderless).tint(PS.action)
                .padding(14)
        }
    }

    @ViewBuilder private var intraopRegional: some View {
        PatientGroup(title: "Regional & neuraxial") {
            ForEach(r.regional) { b in
                blockEditor(b)
                Hairline().padding(.leading, 14)
            }
            Button { patient.update(discrete: true) { $0.regional.append(PatientRegional()) } } label: { Label("Add block", systemImage: "plus.circle") }
                .font(PS.sys(size: 14, weight: .semibold)).buttonStyle(.borderless).tint(PS.action)
                .padding(14)
        }
    }

    @ViewBuilder private var intraopInfusions: some View {
        IntraopInfusionsSection()
    }

    @ViewBuilder private var intraopFluids: some View {
        IntraopFluidsSection()
    }

    /// 1.12 (Ben's notes 3 and 18): the antibiotics charted in Case Timers (read-only), the notable medications as chips with
    /// their doses, and the free text the page had (PatientMedicationViews.swift).
    @ViewBuilder private var intraopMeds: some View {
        // "+ Antibiotic" and "+ Heparin" open in place on the page (1.12, Nov 12); "Open Case Timers" and "Open Heparin & ACT" open Case
        // Timers at that card, and "Which antibiotic?" the surgical prophylaxis reference, each as a page of the stack the editor is in.
        IntraopMedicationsPage(openCaseTimers: { card in
            CaseTimersUI.shared.target = card
            onOpenRoute("case-timers")
        }, openRoute: { onOpenRoute($0) })
    }

    @ViewBuilder private var intraopEvents: some View {
        PatientGroup(title: "Events") {
            toggleRow("No notable events", nil, bind(\.noEvents))
            if !r.noEvents {
                PatientTextField(label: "What happened", prompt: "Hypotension, arrhythmia, bronchospasm, bleeding…", text: bind(\.events))
                Button {
                    Haptics.light()
                    patient.update(discrete: true) { $0.events = EventEntry.stamped($0.events, now: Date()) }
                } label: { Label("Add the time now", systemImage: "clock") }
                    .buttonStyle(GhostButtonStyle())
                    .padding(.horizontal, 14).padding(.bottom, 12)
            }
        }
        // 1.11 (P1-10): how the airway is left (airwayAtEnd) is recorded once, in the Airway Course's "At handoff" row (and
        // Status & Plan's Airway chips); the Remains intubated / Extubated buttons and the Ventilation field that repeated
        // it here are gone.
    }

    @ViewBuilder private var intraopEcho: some View {
        // The probe's safety first: one tap to the TEE screen from where the TEE is recorded.
        PatientGroup(title: nil) { teeLinkRow }
        // 1.10 (Ben, notes-img3): the pre-bypass and post-bypass exams (IntraopEchoEditor.swift).
        IntraopEchoExams()
        PatientGroup(title: "Echo summary") {
            PatientChipRow(label: "Add a finding") {
                WrapLayout(spacing: 7) {
                    ForEach(PatientFunctional.echoPhrases, id: \.self) { phrase in
                        Button {
                            patient.update(discrete: true) { $0.echo = $0.echo.isEmpty ? phrase : $0.echo + "; " + phrase }
                        } label: {
                            Text(phrase).font(PS.sys(size: 13, weight: .medium)).foregroundStyle(PS.fg2)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(PS.surface2, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            PatientTextField(label: "Summary", prompt: "LV and RV function, valves, effusion, new wall-motion changes", text: bind(\.echo))
        }
    }

    private func lineEditor(_ l: PatientLine) -> some View {
        let idx = r.lines.firstIndex { $0.id == l.id }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu {
                    ForEach(PatientLine.kinds, id: \.self) { k in
                        Button(k) { if let i = idx { patient.update(discrete: true) { $0.lines[i].kind = k } } }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(l.kind).font(PS.sys(size: 14.5, weight: .semibold)).foregroundStyle(PS.fg)
                        Image(systemName: "chevron.up.chevron.down").font(PS.sys(size: 11, weight: .semibold)).foregroundStyle(PS.fg3)
                    }
                }
                Spacer()
                Button(role: .destructive) { if let i = idx { patient.update(discrete: true) { $0.lines.remove(at: i) } } } label: { Image(systemName: "trash").foregroundStyle(PS.fg3) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove this line")
            }
            HStack(spacing: 8) {
                FocusBox { f in
                    TextField("Size", text: Binding(get: { idx.map { patient.record.lines[$0].size } ?? "" }, set: { v in if let i = idx { patient.update { $0.lines[i].size = v } } }))
                        .focused(f)
                        .padding(8).background(PS.surface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .frame(width: 90)
                FocusBox { f in
                    TextField("Site", text: Binding(get: { idx.map { patient.record.lines[$0].site } ?? "" }, set: { v in if let i = idx { patient.update { $0.lines[i].site = v } } }))
                        .focused(f)
                        .padding(8).background(PS.surface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .font(PS.sys(size: 14))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func blockEditor(_ b: PatientRegional) -> some View {
        let idx = r.regional.firstIndex { $0.id == b.id }
        let names = (refs.bundle?.regional?.blocks ?? []).map(\.name) + ["Spinal", "Epidural", "Combined spinal-epidural"]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu {
                    ForEach(names, id: \.self) { n in
                        Button(n) { if let i = idx { patient.update(discrete: true) { $0.regional[i].technique = n } } }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(b.technique.isEmpty ? "Choose the technique" : b.technique).font(PS.sys(size: 14.5, weight: .semibold)).foregroundStyle(b.technique.isEmpty ? PS.action : PS.fg).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.up.chevron.down").font(PS.sys(size: 11, weight: .semibold)).foregroundStyle(PS.fg3)
                    }
                }
                Spacer()
                Button(role: .destructive) { if let i = idx { patient.update(discrete: true) { $0.regional.remove(at: i) } } } label: { Image(systemName: "trash").foregroundStyle(PS.fg3) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove this block")
            }
            PatientChoice(options: [(id: "Left", label: "Left"), (id: "Right", label: "Right"), (id: "Bilateral", label: "Bilateral"), (id: "Midline", label: "Midline")],
                          selection: Binding(get: { idx.flatMap { i in patient.record.regional[i].side.isEmpty ? nil : patient.record.regional[i].side } }, set: { v in if let i = idx { patient.update { $0.regional[i].side = v ?? "" } } }))
            FocusBox { f in
                TextField("Drug, concentration and volume", text: Binding(get: { idx.map { patient.record.regional[$0].drug } ?? "" }, set: { v in if let i = idx { patient.update { $0.regional[i].drug = v } } }), axis: .vertical)
                    .focused(f)
                    .font(PS.sys(size: 14))
                    .padding(8).background(PS.surface2, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Toggle("Catheter left in", isOn: Binding(get: { idx.map { patient.record.regional[$0].catheter } ?? false }, set: { v in if let i = idx { patient.update(discrete: true) { $0.regional[i].catheter = v } } }))
                .font(PS.sys(size: 14)).tint(PS.action)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Plan

    @ViewBuilder private var plan: some View {
        PatientGroup(title: "Disposition") {
            PatientChipRow(label: nil) {
                PatientChoice(options: PatientCatalog.dispositions.map { (id: $0, label: $0) }, selection: bind(\.disposition))
            }
        }
        PatientGroup(title: "Pain plan") {
            PatientTextField(label: "Analgesia", prompt: "Blocks, catheters, multimodal, PCA", text: bind(\.painPlan))
        }
        PatientGroup(title: "Monitoring") {
            PatientTextField(label: "When to call", prompt: "e.g. SBP under 90, SpO₂ under 92%, urine under 0.5 mL/kg/h", text: bind(\.callIf))
        }
        PatientGroup(title: "To do & concerns") {
            PatientTextField(label: "For the next team", prompt: "Labs to check, antibiotic redosing, CPAP, glucose, drains", text: bind(\.todos))
        }
    }
}

/// The History editor's summary rows, out of the view so they can be tested.
enum PatientHistoryRows {
    /// The "Medications & allergies" row (1.9): the allergies and the medications as the summary gives them, the lists
    /// and then the text typed before 1.9 while the lists do not hold it.
    static func medsSummary(_ r: PatientRecord) -> String {
        let c = r.capitalized
        var meds = c.homeMeds.map(\.text).filter { !$0.isEmpty }
        let typed = c.medications.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty, meds.isEmpty || !MedicationCatalog.covers(r.homeMeds, legacy: r.medications) { meds.append(typed) }
        let allergies = PatientAllergyText.line(r)?.text
        let none = allergies == "No known drug allergies"
        if none && meds.isEmpty { return "No known drug allergies" }
        var parts: [String] = []
        if let a = allergies { parts.append(none ? "NKDA" : "Allergies: " + a) }
        if !meds.isEmpty { parts.append(meds.joined(separator: "; ")) }
        return parts.isEmpty ? "None recorded" : parts.joined(separator: " · ")
    }
}
