import SwiftUI

/// Saved posts, opened from More (the tab bar holds Feed, My Patient, Reference and More).
struct SavedView: View {
    @Environment(PostStore.self) private var store
    @Environment(SavedStore.self) private var saved
    @Environment(SpeechPlayer.self) private var speech
    var onOpenPost: (Post) -> Void
    var onOpenPaper: (URL) -> Void

    @Environment(PaperNotes.self) private var notes
    @State private var query = ""

    /// Saved posts and the ones with a note, narrowed by the search (the post's words or the note's).
    private var posts: [Post] {
        let all = store.posts.filter { saved.contains($0.id) || !notes[$0.id].isEmpty }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        let noted = notes.ids(matching: q)
        return all.filter { noted.contains($0.id) || $0.searchText.contains(q) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if posts.isEmpty && !query.isEmpty {
                    ContentUnavailableView.search(text: query).padding(.top, 60)
                } else if posts.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing saved yet", systemImage: "bookmark")
                    } description: {
                        Text("Tap the bookmark on any post. Saved posts sync through iCloud to your other devices.")
                    }
                    .padding(.top, 60)
                } else {
                    HStack {
                        Eyebrow(text: "\(posts.count) saved · synced with iCloud")
                        Spacer()
                        Button { speech.play(posts) } label: { Label("Listen to all", systemImage: "headphones") }
                            .buttonStyle(GhostButtonStyle())
                    }
                    .padding(.bottom, 4)
                    ForEach(posts) { post in
                        VStack(alignment: .leading, spacing: 6) {
                            PostCard(post: post, onOpen: { onOpenPost(post) }, onOpenPaper: { onOpenPaper($0) })
                            if !notes[post.id].isEmpty {
                                Label(notes[post.id], systemImage: "pencil.line")
                                    .font(PS.sys(size: 13)).foregroundStyle(PS.fg2).padding(.horizontal, 18)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .readableWidth()
            .padding(.bottom, 24)
        }
        .background(FeedBackground())
        .scrollContentBackground(.hidden)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Saved posts and notes")
        .navigationTitle("Saved")
        .navigationBarTitleDisplayMode(.large)
    }
}
