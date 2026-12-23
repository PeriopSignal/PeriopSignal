import SwiftUI
import UIKit

/// "Report a problem" (1.14): an email in the reader's own mail app that names the exact post or tool. Hidden until
/// reference.json gives an address ("contact": {"email": …}); nothing from My Patient is in it.
enum ReportProblem {
    static func url(_ item: String, id: String, to address: String?) -> URL? {
        guard let address, address.contains("@") else { return nil }
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = address
        c.queryItems = [
            URLQueryItem(name: "subject", value: "Periop Signal: " + item),
            URLQueryItem(name: "body", value: "What is wrong:\n\n\nWhat it should say, and the source:\n\n\n(No patient details, please.)\n\n" + item + "\n" + id + "\nApp " + v),
        ]
        // A plus in an address or a title would be read as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url
    }
}

struct ReportProblemButton: View {
    @Environment(ReferenceStore.self) private var refs
    @Environment(\.openURL) private var openURL
    var item: String
    var id: String

    var body: some View {
        if let url = ReportProblem.url(item, id: id, to: refs.bundle?.contact?.email) {
            Button { openURL(url) } label: { Label("Report a problem", systemImage: "exclamationmark.bubble") }
        }
    }
}
