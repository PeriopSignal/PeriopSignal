import Foundation

// One-tap entry on the Intraoperative tab (1.14). Everything ends up in the same text the user can type.

/// The tube's size and depth inside its line ("8.0 cuffed ETT (23 cm)"): a tap changes that part and leaves the other words.
enum TubeEntry {
    static let sizes = ["6.0", "6.5", "7.0", "7.5", "8.0", "8.5"]
    static let depths = ["20", "21", "22", "23", "24"]

    private static let sizeRx = try! NSRegularExpression(pattern: #"(?<![\d.])(?:10|[2-9])(?:\.\d)?(?![\d.])(?!\s*(?:cm|fr))"#, options: .caseInsensitive)
    private static let depthRx = try! NSRegularExpression(pattern: #"(?<![\d.])\d{2}(?=\s*cm\b)|(?<=\bat |@ |@)\d{2}(?![\d.])"#, options: .caseInsensitive)

    private static func range(_ rx: NSRegularExpression, _ s: String) -> Range<String.Index>? {
        rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).flatMap { Range($0.range, in: s) }
    }

    /// A double-lumen tube is sized in French and set deeper: these chips are not for it.
    static func isDoubleLumen(_ tube: String) -> Bool {
        tube.range(of: #"\b(?:dlt|double|fr|french)\b|\dfr\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func size(_ tube: String) -> String? { range(sizeRx, tube).map { String(tube[$0]) } }
    static func depth(_ tube: String) -> String? { range(depthRx, tube).map { String(tube[$0]) } }

    static func setting(size: String, in tube: String) -> String {
        var t = tube.trimmingCharacters(in: .whitespaces)
        if let r = range(sizeRx, t) { t.replaceSubrange(r, with: size); return t }
        if t.isEmpty { return size + " ETT" }
        // A depth tapped first: "(22 cm)".
        return t.hasPrefix("(") ? size + " ETT " + t : size + " " + t
    }

    static func setting(depth: String, in tube: String) -> String {
        var t = tube.trimmingCharacters(in: .whitespaces)
        if let r = range(depthRx, t) { t.replaceSubrange(r, with: depth); return t }
        return (t.isEmpty ? "" : t + " ") + "(" + depth + " cm)"
    }
}

enum EventEntry {
    /// "10:42 " ready to type after, on from what is there. A time just added is not added twice.
    static func stamped(_ events: String, now: Date) -> String {
        let t = PatientSummary.time(now)
        let e = events.trimmingCharacters(in: .whitespacesAndNewlines)
        if e.isEmpty { return t + " " }
        return e.hasSuffix(t) ? e + " " : e + "; " + t + " "
    }
}
