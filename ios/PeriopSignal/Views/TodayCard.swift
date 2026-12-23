import SwiftUI

/// The thin strip under the masthead: the brand's ECG hairline and one line saying how many new
/// publications there are (they sit at the top of the feed already), with Listen on the right.
struct TodayHero: View {
    @Environment(PostStore.self) private var store
    @Environment(ReadStore.self) private var read
    @Environment(SpeechPlayer.self) private var speech
    var onOpen: (Post) -> Void
    @State private var drawn: CGFloat = 0

    var body: some View {
        // Worked out once: this redraws with every letter typed in the feed's search.
        let mine = store.forYouPosts
        let unread = read.unread(in: mine)
        // Posts that arrived since the previous visit (the site's "New" marker).
        let fresh = mine.filter { store.newIDs.contains($0.id) }
        // What Listen plays: new since the last visit, else the unread backlog.
        let listenable = fresh.isEmpty ? unread : fresh
        VStack(alignment: .leading, spacing: 0) {
            ECGLine(progress: drawn)
                .stroke(PS.accent.opacity(0.85), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                .frame(height: 20)
                .padding(.vertical, 10)
                .onAppear { withAnimation(.easeInOut(duration: 1.4)) { drawn = 1 } }
            HStack(alignment: .center, spacing: 8) {
                if !listenable.isEmpty { Circle().fill(PS.accent).frame(width: 7, height: 7) }
                Text(line(fresh: fresh.count, unread: unread.count))
                    .font(PS.sys(size: 14, weight: listenable.isEmpty ? .regular : .semibold))
                    .foregroundStyle(listenable.isEmpty ? PS.fg3 : PS.fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 8)
                if !listenable.isEmpty {
                    Button {
                        Haptics.light()
                        speech.play(listenable)
                    } label: { Text("Listen · \(Self.minutes(listenable)) min") }
                    .buttonStyle(TextButtonStyle(color: PS.accent, size: 13))
                }
            }
            .padding(.bottom, 10)
            .contextMenu {
                if !unread.isEmpty {
                    Button { withAnimation(.snappy) { read.markAllRead(unread) } } label: { Label("Mark all as read", systemImage: "checkmark.circle") }
                }
                if let first = listenable.first {
                    Button { onOpen(first) } label: { Label("Open the first one", systemImage: "text.book.closed") }
                }
            }
        }
        .animation(.snappy, value: unread.count)
    }

    private func line(fresh n: Int, unread u: Int) -> String {
        if store.posts.isEmpty { return "Loading the feed…" }
        if n > 0 { return "\(n) new publication\(n == 1 ? "" : "s") since your last visit" }
        if u > 0 { return "\(u) unread publication\(u == 1 ? "" : "s") at the top" }
        return "Nothing new since your last visit"
    }

    /// Listening time: the recordings' real length where they exist, ~165 words a minute otherwise.
    @MainActor private static func minutes(_ posts: [Post]) -> Int {
        max(1, Int((posts.reduce(0) { $0 + SpeechPlayer.seconds(for: $1) } / 60).rounded()))
    }
}
