import Foundation

// MARK: - Rules that read My Patient: the ASA suggestion, score pre-fills, prompts and the handoff text.

struct AsaSuggestion: Hashable {
    var level: Int
    /// The findings that set it, highest class first.
    var reasons: [AsaReason]
    var emergency: Bool
    var label: String { "ASA " + PatientRules.roman(level) + (emergency ? "E" : "") }
    /// The findings at the suggested class ("Coronary disease or MI, over 3 months; COPD").
    var topFindings: [String] { reasons.filter { $0.level == level }.map(\.finding) }
}

/// One recorded finding and the ASA example class it matches.
struct AsaReason: Hashable {
    /// What is recorded: "COPD", "BMI 41.2".
    var finding: String
    var level: Int
    /// The ASA's example, when it says more than the finding: "history (>3 months) of MI, CVA, TIA, or CAD/stents".
    var example: String?
    /// 1.12: the class is this app's, from the ASA's definition of the class (the ASA gives no example), not an ASA example;
    /// `example` is then nil and the table says "By definition" with the definition in words.
    var byDefinition = false

    /// "By definition: severe systemic disease" for a class given by definition, nil otherwise.
    var definitionLine: String? {
        guard byDefinition, let w = PatientFunctional.asaDefinitionWords(level) else { return nil }
        return "By definition: " + w
    }
}

/// A test or tool the record suggests opening next.
struct PatientPrompt: Hashable, Identifiable {
    var id: String
    var title: String
    var why: String
    /// RefRoute key ("score:rcri", "airway", "neuraxial", "quickref:mhaus-mh").
    var route: String
    /// Done: the saved result's one-line summary.
    var done: String?
}

enum PatientRules {
    static func roman(_ n: Int) -> String {
        let r = ["", "I", "II", "III", "IV", "V", "VI"]
        return n >= 0 && n < r.count ? r[n] : "\(n)"
    }

    private static func f(_ v: Double) -> String { NumText.short(v) }

    // MARK: ASA

    /// The class a problem's ASA example gives for this patient: the pediatric example under 18 (or the obstetric one,
    /// which applies at any age), the adult or obstetric example otherwise.
    /// An adult problem the ASA's examples do not name takes its class by the ASA's definition of the classes (1.12, Ben).
    static func asaLevel(_ p: PatientProblem, _ r: PatientRecord) -> Int? {
        guard r.isChild else { return p.asa ?? asaDefinitionLevel(p, r) }
        return p.peds ?? (PatientCatalog.system(of: p.id)?.id == "ob" ? p.asa : nil)
    }

    /// Adult problems deliberately given no class (Ben, Nov 12): the ASA's examples do not name them and neither does his
    /// table of classes by definition. The test enumerating the catalog reads this list. Heparin-induced thrombocytopenia and
    /// heparin resistance joined it the same day (Ben, Nov 12, a later note: no class for either).
    static let asaNoClass: Set<String> = ["visual-impairment", "bph", "gastric-bypass", "dysphagia", "full-stomach", "declines-blood",
                                          "mdro", "isolation", "uterine-rupture-past", "fracture", "hit", "heparin-resistance"]

    /// The class an adult problem takes by definition, when the ASA gives it no example. Most carry one (`asaDef`); four take
    /// a recorded detail into account (Ben, Nov 12): chronic kidney disease is class III, also with no stage, and class II
    /// only at stage 1 or 2; DVT or PE is class III when its timing is acute and class II otherwise; a malignancy, and the
    /// Genitourinary page's prostate cancer (the same fact, from the same status), is class II when in remission and not
    /// metastatic and class III otherwise (active, metastatic, or no status recorded).
    static func asaDefinitionLevel(_ p: PatientProblem, _ r: PatientRecord) -> Int? {
        guard p.asa == nil, let base = p.asaDef else { return nil }
        switch p.id {
        case "ckd": return r.hx.ckdStage == "1" || r.hx.ckdStage == "2" ? 2 : 3
        case "vte": return r.hx.vteTiming == "acute" ? 3 : 2
        case "malignancy", "prostate-cancer": return r.hx.malignancyStatus == "remission" && !r.hx.malignancyMetastatic ? 2 : 3
        default: return base
        }
    }

    /// Under 6 weeks old: the ASA's pediatric examples put full-term infants under 6 weeks (and premature infants
    /// under 60 weeks postconceptual age) in class III.
    static let sixWeeksInYears = 6.0 * 7 / 365.25

    /// The highest class among the ASA's examples that the record matches (adult and obstetric; pediatric under 18) and,
    /// for an adult, the classes the ASA's definitions give the other problems (1.12), with E for an emergency. None when nothing is recorded and "no significant history" is not set.
    static func asaSuggestion(_ r: PatientRecord) -> AsaSuggestion? {
        let child = r.isChild
        var found: [AsaReason] = []
        /// The example is shown only when it adds to the finding's own words ("COPD" is not repeated).
        func example(_ finding: String, _ ex: String?) -> String? {
            guard let ex, ex.lowercased() != finding.lowercased() else { return nil }
            return ex
        }
        for p in PatientCatalog.allProblems where r.problems.contains(p.id) {
            guard let a = asaLevel(p, r) else { continue }
            // One fact, one line: the Genitourinary prostate cancer is the Malignancy item's Prostate chip (PatientMalignancy).
            if p.id == PatientMalignancy.prostateProblem, r.problems.contains(PatientMalignancy.problemID) { continue }
            let ex = child && p.peds != nil ? p.pedsExample : p.asaExample
            let finding = asaFinding(p, r)
            let byDefinition = !child && p.asa == nil
            found.append(AsaReason(finding: finding, level: a, example: example(finding, ex), byDefinition: byDefinition))
        }
        if child {
            if let a = r.ageYears, a < sixWeeksInYears, !r.problems.contains("p-infant6wk"), !r.problems.contains("p-premature60") {
                found.append(AsaReason(finding: "Age under 6 weeks", level: 3, example: "full-term infants <6 weeks of age"))
            }
            if r.anesthesiaHistory.contains("difficult-airway") {
                found.append(AsaReason(finding: "Known difficult airway", level: 3, example: "difficult airway"))
            }
        } else {
            if let b = r.bmi {
                let bmi = "BMI " + String(format: "%.1f", b)
                if b >= 40 { found.append(AsaReason(finding: bmi, level: 3, example: "morbid obesity (BMI ≥40)")) }
                else if b > 30 { found.append(AsaReason(finding: bmi, level: 2, example: "obesity (30 < BMI < 40)")) }
            }
            if r.smoking == "current" { found.append(AsaReason(finding: "Current smoker", level: 2, example: nil)) }
        }
        guard let top = found.map(\.level).max() else {
            guard r.noHistory else { return nil }
            let healthy = child ? "healthy (no acute or chronic disease), normal BMI percentile for age" : "healthy, non-smoking, no or minimal alcohol use"
            return AsaSuggestion(level: 1, reasons: [AsaReason(finding: "No systemic disease recorded", level: 1, example: healthy)], emergency: r.emergency)
        }
        // Highest class first; the order recorded within a class.
        let reasons = found.enumerated().sorted { $0.element.level != $1.element.level ? $0.element.level > $1.element.level : $0.offset < $1.offset }.map(\.element)
        return AsaSuggestion(level: top, reasons: reasons, emergency: r.emergency)
    }

    /// What the ASA table calls a recorded problem: its label, except severe valve disease, named by its lesions
    /// ("Aortic stenosis, severe") or, saved before 1.8.1 without its valve, "Severe valve disease, valve not recorded".
    static func asaFinding(_ p: PatientProblem, _ r: PatientRecord) -> String {
        // "aki" saved before 1.9 keeps the label it had then (PatientHistoryDetails.akiBefore19).
        if p.id == "aki", r.hx.akiBefore19 { return "Acute kidney injury, or ESRD not on scheduled dialysis" }
        guard p.id == "valve-severe" else { return p.label }
        var lesions: [String] = []
        for (v, name) in PatientHistoryDetails.valveNames {
            let x = r.hx.valve(v)
            if x.stenosis, x.stenosisGrade == "severe" { lesions.append(name + " stenosis, severe") }
            if x.regurgitation, x.regurgitationGrade == "severe" { lesions.append(name + " regurgitation, severe") }
        }
        if lesions.isEmpty { return p.label + ", valve not recorded" }
        return lesions.joined(separator: "; ")
    }

    /// The class to show: the clinician's choice, with E from their choice or from the urgency.
    static func asaText(_ r: PatientRecord) -> String? {
        guard let c = r.asaClass else { return nil }
        return "ASA " + roman(c) + ((r.asaE ?? r.emergency) ? "E" : "")
    }

    // MARK: Score pre-fills

    /// The answers the record already gives for a score, so the calculator opens with them ticked.
    static func prefill(_ scoreId: String, _ r: PatientRecord) -> ScoreSelection {
        var s = ScoreSelection()
        let fromProblems = { (key: KeyPath<PatientProblem, String?>) -> Set<String> in
            Set(PatientCatalog.allProblems.filter { r.problems.contains($0.id) }.compactMap { $0[keyPath: key] })
        }
        switch scoreId {
        case "rcri":
            var on = fromProblems(\.rcri)
            if r.highRiskSurgery { on.insert("surgery") }
            if r.medFlags.contains("insulin") && (r.has("dm") || r.has("insulin")) { on.insert("insulin") }
            if let cr = r.labs["cr"], cr > 2.0 { on.insert("creatinine") }
            s.on = on
        case "ariscat":
            if let a = r.ageYears { s.choices["age"] = a <= 50 ? "≤ 50" : (a <= 80 ? "51–80" : "> 80") }
            if let o = r.vitals["spo2"] { s.choices["spo2"] = o >= 96 ? "≥ 96%" : (o > 90 ? "91–95%" : "≤ 90%") }
            // Any respiratory infection (URI, pneumonia, other) and a recent COVID-19 (Infectious) are ARISCAT's respiratory
            // infection in the last month.
            if !r.problems.isDisjoint(with: respiratoryInfections) || r.has("covid-recent") { s.on.insert("infection") }
            if let hb = r.labs["hb"], hb <= 10 { s.on.insert("anemia") }
            if let i = r.incision { s.choices["incision"] = i }
            if let d = r.duration { s.choices["duration"] = d }
            if r.emergency { s.on.insert("emergency") }
        case "stopbang":
            s.on = fromProblems(\.stopBang)
            if let b = r.bmi, b > 35 { s.on.insert("bmi") }
            if let a = r.ageYears, a > 50 { s.on.insert("age") }
            if r.airwaySigns.contains("neck40") { s.on.insert("neck") }
            if r.sex == .male { s.on.insert("gender") }
        case "apfel":
            if r.sex == .female { s.on.insert("female") }
            if let sm = r.smoking, sm != "current" { s.on.insert("nonsmoker") }
            if r.anesthesiaHistory.contains("ponv") { s.on.insert("history") }
        default: break
        }
        return s
    }

    /// The Respiratory page's infections (1.8.1).
    static let respiratoryInfections: Set<String> = ["uri", "pneumonia", "resp-infection-other"]

    /// "RCRI 1 · Class II · 1 predictor": a saved result in one line.
    static func scoreLine(_ id: String, _ sc: PatientScore) -> String {
        let name = Scores.byID(id)?.short ?? id.uppercased()
        var s = name + (sc.points.map { " \($0)" } ?? "")
        if let l = sc.label { s += " · " + l }
        return s
    }

    // MARK: Prompts

    static func prompts(_ r: PatientRecord) -> [PatientPrompt] {
        var out: [PatientPrompt] = []
        func score(_ id: String, _ why: String) {
            out.append(PatientPrompt(id: id, title: Scores.byID(id)?.name ?? id, why: why, route: "score:" + id, done: r.scores[id].map { scoreLine(id, $0) }))
        }
        if r.isAdult {
            // The RCRI was derived and validated for noncardiac surgery only.
            if !cardiacSurgery(r) { score("rcri", "Cardiac risk before noncardiac surgery") }
            score("ariscat", "Postoperative pulmonary complications")
            score("stopbang", "Obstructive sleep apnea screen")
            if r.anesthetic.isEmpty || r.anesthetic.contains("ga") { score("apfel", "Nausea and vomiting risk, with the prophylaxis plan") }
        }
        let blocks = r.anesthetic.contains("neuraxial") || r.anesthetic.contains("regional")
        if blocks && (r.medFlags.contains("anticoagulant") || r.medFlags.contains("p2y12")) {
            out.append(PatientPrompt(id: "neuraxial", title: "Anticoagulant timing", why: "A block is planned with an anticoagulant or P2Y12 inhibitor listed (ASRA)", route: "neuraxial", done: nil))
        }
        if r.lastSolids != nil || r.lastClears != nil || r.medFlags.contains("glp1") {
            out.append(PatientPrompt(id: "fasting", title: "Fasting check", why: r.medFlags.contains("glp1") ? "GLP-1 receptor agonist listed" : "Last intake recorded", route: "fasting", done: nil))
        }
        if airwayPredictors(r).count >= 2 || r.anesthesiaHistory.contains("difficult-airway") {
            out.append(PatientPrompt(id: "airway", title: "Airway guide", why: "Difficult-airway predictors recorded", route: "airway", done: nil))
        }
        if r.anesthesiaHistory.contains("mh") {
            out.append(PatientPrompt(id: "mh", title: "Malignant hyperthermia", why: "Personal or family history: plan a trigger-free anesthetic", route: "quickref:mhaus-mh", done: nil))
        }
        if r.hx.hasValveDisease || r.has("valve-severe") {
            out.append(PatientPrompt(id: "valves", title: "Valve grading", why: "Valve disease recorded", route: "valves", done: nil))
        }
        return out
    }

    // MARK: Airway

    /// The airway signs recorded, with Mallampati III–IV and the history items the ASA's 2022 guideline names
    /// (previous difficult airway, sleep apnea, obesity) counted in.
    static func airwayPredictors(_ r: PatientRecord) -> [String] {
        var out = PatientAirway.signs.filter { r.airwaySigns.contains($0.id) }.map(\.label)
        if let m = r.mallampati, m >= 3 { out.insert("Mallampati " + roman(m), at: 0) }
        if r.anesthesiaHistory.contains("difficult-airway") { out.insert("Known difficult airway", at: 0) }
        if r.has("osa") { out.append("Obstructive sleep apnea") }
        if let b = r.bmi, b >= 30 { out.append("BMI " + String(format: "%.1f", b)) }
        return out
    }

    // MARK: Fluids

    static func fluidLine(_ r: PatientRecord, ids: [String]) -> String? {
        let parts = PatientCatalog.fluids.filter { ids.contains($0.id) }.compactMap { fl -> String? in
            guard let v = r.fluids[fl.id], v > 0 else { return nil }
            let unit = fl.unit == "units" ? (v == 1 ? "unit" : "units") : fl.unit
            return fl.label + " " + f(v) + " " + unit
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }
}

/// The airway examination's findings, grouped as the exam is done. Nonreassuring findings from the ASA's
/// examination table (2003 and 2013 difficult-airway guidelines) and the features its 2022 guideline lists; the
/// 2022 guideline gives no cutoffs and finds no single sign consistently more predictive than another.
enum PatientAirway {
    static let signs: [PatientFlag] = [
        PatientFlag("mouth", "Mouth opening under 3 cm", "Interincisor distance"),
        PatientFlag("tmd", "Thyromental distance under 3 fingerbreadths"),
        PatientFlag("smd", "Sternomental distance 12.5 cm or less", "Head fully extended, mouth closed (Savva 1994)"),
        PatientFlag("neck", "Limited neck movement", "Cannot touch chin to chest, or cannot extend the neck"),
        PatientFlag("jaw", "Cannot protrude the jaw", "Lower incisors cannot come in front of the upper incisors"),
        PatientFlag("ulbt", "Upper lip bite test class III", "Lower incisors cannot bite the upper lip (Khan 2003)"),
        PatientFlag("incisors", "Long or prominent upper incisors"),
        PatientFlag("palate", "High-arched or very narrow palate"),
        PatientFlag("mandible", "Stiff mandibular space", "Indurated, nonresilient or occupied by a mass"),
        PatientFlag("thick-neck", "Short or thick neck"),
        PatientFlag("neck40", "Neck circumference over 40 cm", "The STOP-BANG item"),
        PatientFlag("beard", "Beard"),
        PatientFlag("edentulous", "No teeth"),
        PatientFlag("radiation", "Neck radiation changes"),
        PatientFlag("mass", "Airway mass or obstruction", "Tumor, abscess, swelling or stridor"),
    ]

    /// Modified Mallampati (Samsoon and Young): what is visible with the mouth open and the tongue out.
    static func mallampati(_ n: Int) -> String {
        switch n {
        case 1: return "Soft palate, fauces, uvula and pillars"
        case 2: return "Soft palate, fauces and uvula"
        case 3: return "Soft palate and the base of the uvula"
        default: return "Soft palate not visible"
        }
    }

    /// "Mallampati III: soft palate and the base of the uvula visible".
    static func mallampatiLine(_ n: Int) -> String {
        "Mallampati " + PatientRules.roman(n) + ": " + mallampati(n).lowercased() + (n >= 4 ? "" : " visible")
    }

    /// Langeron 2000's independent predictors of difficult mask ventilation that the record shows: age over 55,
    /// BMI over 26, beard, lack of teeth, snoring. Two or more predicted it (sensitivity 0.72, specificity 0.73).
    static func langeron(_ r: PatientRecord) -> [String] {
        var out: [String] = []
        if let a = r.ageYears, a > 55 { out.append("age over 55") }
        if let b = r.bmi, b > 26 { out.append("BMI over 26") }
        if r.airwaySigns.contains("beard") { out.append("beard") }
        if r.airwaySigns.contains("edentulous") { out.append("no teeth") }
        // Snoring is a STOP-BANG answer since 1.8.1 (no longer a History item): the saved STOP-BANG's.
        if r.scores["stopbang"]?.on?.contains("snoring") == true { out.append("snoring") }
        return out
    }

    /// Kheterpal 2009's independent predictors of impossible mask ventilation that the record shows: neck
    /// radiation changes, male sex, sleep apnea, Mallampati III or IV, beard. Three or more: markedly increased risk.
    static func kheterpal(_ r: PatientRecord) -> [String] {
        var out: [String] = []
        if r.airwaySigns.contains("radiation") { out.append("neck radiation changes") }
        if r.sex == .male { out.append("male") }
        if r.has("osa") { out.append("sleep apnea") }
        if let m = r.mallampati, m >= 3 { out.append("Mallampati " + PatientRules.roman(m)) }
        if r.airwaySigns.contains("beard") { out.append("beard") }
        return out
    }

    /// The mask-ventilation predictions, for adults: "Langeron 3 of 5: age over 55, BMI over 26, snoring".
    static func maskRisk(_ r: PatientRecord) -> [(text: String, alert: Bool)] {
        guard r.isAdult else { return [] }
        var out: [(text: String, alert: Bool)] = []
        let l = langeron(r), k = kheterpal(r)
        if !l.isEmpty {
            out.append(("Difficult mask ventilation: \(l.count) of 5 Langeron predictors (" + l.joined(separator: ", ") + "); 2 or more predicted it.", l.count >= 2))
        }
        if !k.isEmpty {
            out.append(("Impossible mask ventilation: \(k.count) of 5 Kheterpal predictors (" + k.joined(separator: ", ") + "); 3 or more mark a markedly increased risk.", k.count >= 3))
        }
        return out
    }

    // MARK: Exam normal

    /// What Exam normal sets, shown under its button.
    static let normalExamCaption = "Sets Mallampati II, mouth opening and thyromental distance adequate, full neck range of motion and intact teeth. Change anything after."
    /// The signs a normal exam rules out: mouth opening, thyromental distance, neck movement and no teeth.
    static let normalExamClears: Set<String> = ["mouth", "tmd", "neck", "edentulous"]
    static let intactTeeth = "Intact"

    /// One tap for a normal airway examination: Mallampati II, the signs it rules out taken off (the others stay),
    /// teeth intact, and the exam marked reviewed so the handoff says what was found normal.
    static func applyNormalExam(_ r: inout PatientRecord) {
        r.mallampati = 2
        r.airwaySigns.subtract(normalExamClears)
        r.dentition = intactTeeth
        r.airwayExamReviewed = true
    }

    /// The record shows what Exam normal sets.
    static func isNormalExam(_ r: PatientRecord) -> Bool {
        r.mallampati == 2 && r.airwaySigns.isDisjoint(with: normalExamClears) && r.dentition == intactTeeth && r.airwayExamReviewed
    }

    /// With the exam reviewed, the findings no sign contradicts: "Mouth opening and thyromental distance adequate;
    /// full neck range of motion".
    static func reviewedNormals(_ r: PatientRecord) -> String? {
        guard r.airwayExamReviewed else { return nil }
        let mouth = !r.airwaySigns.contains("mouth"), tmd = !r.airwaySigns.contains("tmd"), neck = !r.airwaySigns.contains("neck")
        var parts: [String] = []
        if mouth && tmd { parts.append("mouth opening and thyromental distance adequate") }
        else if mouth { parts.append("mouth opening adequate") }
        else if tmd { parts.append("thyromental distance adequate") }
        if neck { parts.append("full neck range of motion") }
        guard let first = parts.first else { return nil }
        parts[0] = first.prefix(1).uppercased() + first.dropFirst()
        return parts.joined(separator: "; ")
    }

    // 1.10 (Ben, Nov 7): the Han mask-ventilation grade is gone ("not widely used"). A saved grade is read once into the
    // mask ease and note it meant (PatientAirway.migratedMask) and then dropped; it is not shown or counted on its own.

    /// The stored value for "Intubation" or "LMA" chosen with no ease recorded yet (PatientRecord.intubation and .sga);
    /// "easy", "difficult" and "none" are the older values.
    static let placed = "placed"

    /// "Fiberoptic scope" (Ben, Nov 7); a saved "Flexible scope" reads the same.
    static let fiberoptic = "Fiberoptic scope"

    /// The device as the app names it today: a saved "Flexible scope" is the fiberoptic scope.
    static func deviceName(_ d: String?) -> String? {
        guard let d else { return nil }
        return d.caseInsensitiveCompare("Flexible scope") == .orderedSame ? fiberoptic : d
    }
}

// MARK: - Echo up front

extension PatientRules {
    /// Liver or lung transplant, cardiac surgery and major aortic surgery show the echo findings up front; for any other
    /// case they wait behind "Add echo findings".
    static let echoFirstWords = ["cabg", "valve", "avr", "mvr", "tvr", "tavr", "tavi", "teer", "mitraclip", "lvad", "vad", "heart transplant",
                                 "liver transplant", "lung transplant", "olt", "oht", "blt", "slt", "cardiac", "sternotomy", "coronary",
                                 "ecmo", "mitral", "tricuspid", "myectomy", "maze", "ross", "aortic", "aorta", "aaa", "evar", "tevar",
                                 "fevar", "thromboendarterectomy", "asd", "vsd", "pericardiectomy"]

    /// Cardiac surgery or a transcatheter heart procedure, where the RCRI does not apply (it was derived for
    /// noncardiac surgery; Lee 1999).
    static let cardiacWords = ["cabg", "opcab", "valve", "avr", "mvr", "tvr", "tavr", "tavi", "teer", "mitraclip", "lvad", "heart transplant",
                               "oht", "cardiac", "sternotomy", "coronary", "myectomy", "maze", "ross", "asd", "vsd", "pericardiectomy",
                               "aortic root", "bentall", "arch replacement", "cardiopulmonary bypass"]

    /// Why the RCRI is not shown for a cardiac operation (the Procedure page's risk inputs and the Preprocedure tab's
    /// Cardiopulmonary Evaluation say it).
    static let rcriHiddenNote = "Cardiac surgery: the RCRI is not shown, as it was derived for noncardiac surgery (Lee 1999)."

    /// The procedure list's flag for any recognized procedure, or a keyword in a typed procedure's name. Details and
    /// history ("lap chole s/p CABG", "EGD in an LVAD patient") never count: the RCRI is meant for exactly those
    /// patients having noncardiac surgery.
    static func cardiacSurgery(_ r: PatientRecord) -> Bool {
        r.recognizedProcedures.contains(where: \.cardiac) || matches(r.typedProcedureNames, cardiacWords)
    }

    private static func matches(_ text: String, _ words: [String]) -> Bool {
        guard !text.isEmpty else { return false }
        let p = " " + text.lowercased() + " "
        return words.contains { w in p.range(of: "\\b" + NSRegularExpression.escapedPattern(for: w) + "\\b", options: .regularExpression) != nil }
    }

    static func echoFirst(_ r: PatientRecord) -> Bool {
        r.recognizedProcedures.contains(where: \.echoFirst) || matches(r.typedProcedureNames, echoFirstWords)
    }
}
