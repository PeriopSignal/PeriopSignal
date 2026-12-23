import SwiftUI

/// The two or three feed papers about this operation, at the end of the Preoperative tab; nothing when there are none.
struct CasePapersCard: View {
    @Environment(PatientStore.self) private var patient
    @Environment(PostStore.self) private var store
    @State private var matches: [CasePapers.Match] = []

    private struct Key: Hashable { var words: String; var age: Double?; var posts: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !matches.isEmpty {
                PreopSectionTitle(text: "Papers for this case")
                VStack(spacing: 0) {
                    ForEach(Array(matches.enumerated()), id: \.element) { i, m in
                        NavigationLink(value: m.post) { row(m) }.buttonStyle(.plain)
                        if i < matches.count - 1 { Hairline().padding(.leading, 14) }
                    }
                }
                .background(PS.surface, in: RoundedRectangle(cornerRadius: PS.cardRadius, style: .continuous))
            }
        }
        // Worked out when the operation, the age or the feed changes, not on every keystroke.
        .task(id: Key(words: CasePapers.words(patient.record), age: patient.record.ageYears, posts: store.posts.count)) {
            if store.posts.isEmpty { await store.loadInitial() }
            matches = CasePapers.matches(patient.record, posts: store.posts)
        }
    }

    private func row(_ m: CasePapers.Match) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(m.post.headline).font(PS.serif(size: 15)).foregroundStyle(PS.fg)
                    .lineLimit(3).multilineTextAlignment(.leading)
                Text([m.why, m.post.journal, PSDate.display(m.post.date)].joined(separator: " · "))
                    .font(PS.sys(size: 11.5)).foregroundStyle(PS.fg3).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(PS.sys(size: 12, weight: .semibold)).foregroundStyle(PS.fg3).padding(.top, 4)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}
