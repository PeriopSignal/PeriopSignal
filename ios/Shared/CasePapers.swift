import Foundation

// "Papers for this case" (1.14): the feed's posts that name the operation or the device this case has. A fixed list of
// words, read on the phone; nothing about the case is sent anywhere. No match, nothing shown: a paper that only shares a
// specialty is not listed.

enum CasePapers {
    struct Match: Hashable { var post: Post; var why: String }

    /// What the case says, what a paper's headline or title says, and the words shown ("Liver transplant"). The specific
    /// come first; `wide` ones only fill the places the specific leave.
    private struct Group {
        var label: String
        /// nil for a group picked by something other than the case's words (an empty pattern is an error to NSRegularExpression).
        var caseRx: NSRegularExpression?
        var paperRx: NSRegularExpression
        var wide = false
        init(_ label: String, case c: String?, paper p: String, wide: Bool = false) {
            self.label = label; self.wide = wide
            caseRx = c.map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }
            paperRx = try! NSRegularExpression(pattern: p, options: .caseInsensitive)
        }
    }

    private static let groups: [Group] = [
        Group("CABG", case: #"\bcabg|coronary artery bypass|\bocab\b|opcab"#, paper: #"\bcabg\b|coronary (?:artery )?bypass|off-pump cabg"#),
        Group("Aortic valve", case: #"aortic valve re|\bs?avr\b|bentall|\bross\b|aortic root"#, paper: #"\bsavr\b|surgical aortic valve|aortic valve replacement|aortic root|prosthesis-patient"#),
        Group("TAVR", case: #"\btav[ri]\b|transcatheter aortic"#, paper: #"\btav[ri]\b|transcatheter aortic"#),
        Group("Mitral valve", case: #"\bmitral\b"#, paper: #"\bmitral\b"#),
        Group("Tricuspid valve", case: #"\btricuspid\b"#, paper: #"\btricuspid\b"#),
        Group("Aortic surgery", case: #"aortic (?:arch|dissection|aneurysm)|ascending aort|thoracoabdominal|\btevar\b|\bevar\b|endovascular aneurysm"#, paper: #"aortic (?:dissection|arch|aneurysm|injury)|\btevar\b|\bevar\b|thoracoabdominal|circulatory arrest"#),
        Group("LVAD", case: #"\blvad\b|ventricular assist"#, paper: #"\blvads?\b|ventricular assist|heartmate"#),
        Group("Heart transplant", case: #"heart transplant"#, paper: #"heart transplant|cardiac transplant|donor heart"#),
        Group("Lung transplant", case: #"lung transplant"#, paper: #"lung transplant"#),
        Group("Liver transplant", case: #"liver transplant"#, paper: #"liver transplant|liver graft"#),
        Group("Kidney transplant", case: #"kidney transplant"#, paper: #"(?:kidney|renal) transplant"#),
        Group("ECMO", case: #"\becmo\b|\becls\b"#, paper: #"\becmo\b|\becls\b|\becpr\b|extracorporeal"#),
        Group("Impella or balloon pump", case: #"\bimpella\b|\biabp\b|balloon pump"#, paper: #"\bimpella\b|\biabp\b|balloon pump|microaxial"#),
        Group("AF surgery", case: #"\bmaze\b|appendage"#, paper: #"\bmaze\b|appendage"#),
        Group("Thoracic surgery", case: #"\bvats\b|lobectomy by thora|robotic lobectomy|sleeve lobectomy|bilobectomy|pneumonectomy|wedge resection|segmentectomy|thoracotomy"#, paper: #"one-lung|lung resection|\bvats\b|thoracoscop|post-thoracotomy"#),
        Group("Esophagectomy", case: #"esophagectomy"#, paper: #"o?esophagectomy"#),
        Group("Hip fracture", case: #"hip fracture|hip hemiarthroplasty|intertroch|femoral neck"#, paper: #"hip fracture"#),
        Group("Hip or knee replacement", case: #"(?:hip|knee) arthroplasty"#, paper: #"(?:hip|knee) (?:or knee )?(?:arthroplasty|replacement)"#),
        Group("Shoulder surgery", case: #"shoulder|rotator cuff"#, paper: #"\bshoulder|interscalene"#),
        Group("Cesarean and labor", case: #"cesarean|labor (?:epidural|analgesia)|vaginal delivery"#, paper: #"c(?:a)?esarean|postpartum|labou?r epidural|obstetric|pre-?eclampsia"#),
        Group("Tonsillectomy", case: #"tonsillectomy"#, paper: #"tonsillectomy"#),
        Group("Cholecystectomy", case: #"cholecystectomy"#, paper: #"lap chole|cholecystectomy"#),
        Group("Major abdominal surgery", case: #"colectomy|whipple|hepatectomy|anterior resection|exploratory laparotomy|pancreatectomy|gastrectomy"#, paper: #"abdominal surgery|colorectal|laparotom|pancreat(?:ic|ectomy)|hepatectomy|liver resection"#),
        Group("Congenital heart disease", case: #"congenital|fontan|norwood|tetralogy|glenn"#, paper: #"congenital heart|fontan|norwood|tetralogy|infant heart"#),
    ]
    private static let cardiac = Group("Cardiac surgery", case: nil, paper: #"(?<!non)(?<!non-)cardiac surgery|cardiopulmonary bypass"#, wide: true)

    private static func found(_ rx: NSRegularExpression, _ s: String) -> Bool {
        rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// What the case is, in words: its operations and its support devices.
    static func words(_ r: PatientRecord) -> String {
        let devices: [String] = r.devices.filter { !$0.removed }.compactMap {
            switch $0.kind {
            case .ecmoDrainage, .ecmoReturn: return "ECMO"
            case .lvad: return "LVAD"
            case .iabp: return "IABP"
            case .impella: return "Impella"
            default: return nil
            }
        }
        return (r.plannedItems.map(\.text) + devices).joined(separator: "; ")
    }

    static func matches(_ r: PatientRecord, posts: [Post], limit: Int = 3) -> [Match] {
        let text = words(r)
        guard !text.isEmpty else { return [] }
        var mine = groups.filter { g in g.caseRx.map { found($0, text) } ?? false }
        if r.recognizedProcedures.contains(where: \.cardiac) { mine.append(cardiac) }
        guard !mine.isEmpty else { return [] }
        var out: [(m: Match, rank: Int)] = []
        for p in posts {
            let children = p.topics.contains("pediatric") || p.topics.contains("pedsCardiac")
            let paper = p.headline + " " + (p.title ?? "")
            guard let g = mine.first(where: { found($0.paperRx, paper) }) else { continue }
            // A paper about children is not for an adult, and the other way about; congenital disease is both.
            if g.label != "Congenital heart disease", r.ageYears != nil, children != r.isChild { continue }
            out.append((Match(post: p, why: g.label), (g.wide ? 0 : 4) + (p.isLandmark ? 2 : 0) + min(p.impact, 3)))
        }
        return out.sorted { ($0.rank, $0.m.post.date) > ($1.rank, $1.m.post.date) }.prefix(limit).map(\.m)
    }
}
