import WidgetKit
import SwiftUI

struct FeedProvider: TimelineProvider {
    func placeholder(in context: Context) -> FeedEntry {
        FeedEntry(date: Date(), post: .sample, newThisWeek: 4, isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (FeedEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context)); return
        }
        completion(entry(from: Self.savedDigest()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FeedEntry>) -> Void) {
        Task {
            let digest = await Self.latestDigest()
            let next = Calendar.current.date(byAdding: .hour, value: 3, to: Date()) ?? Date().addingTimeInterval(3 * 3600)
            completion(Timeline(entries: [entry(from: digest)], policy: .after(next)))
        }
    }

    /// The digest's own file, tagged with the posts.json it was made from. The feed itself is not kept here.
    private static var saved: SavedDownload { .inApplicationSupport("widget-digest.json", remote: FeedLoader.feedURL) }

    private static func savedDigest() -> WidgetDigest? {
        saved.data.flatMap { try? JSONDecoder().decode(WidgetDigest.self, from: $0) }
    }

    /// The saved digest while posts.json has not changed (nothing is downloaded or decoded then), else a new one.
    private static func latestDigest() async -> WidgetDigest? {
        let old = savedDigest()
        guard case .changed(let data, let tag)? = try? await saved.check(holdsCopy: old != nil),
              let feed = try? FeedLoader.decode(data) else { return old }
        let new = WidgetDigest(feed: feed)
        if let d = try? JSONEncoder().encode(new) { saved.save(d, tag: tag) }
        // The feed the widget kept before 1.13.
        try? FileManager.default.removeItem(at: FeedLoader.saved.file)
        return new
    }

    private func entry(from digest: WidgetDigest?) -> FeedEntry {
        FeedEntry(date: Date(), post: digest?.post, newThisWeek: digest?.newThisWeek() ?? 0, isPlaceholder: false)
    }
}

struct PeriopSignalWidget: Widget {
    let kind = "PeriopSignalWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FeedProvider()) { entry in
            PeriopSignalWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Latest landmark paper")
        .description("The newest practice-changing paper from Periop Signal.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct PeriopSignalWidgetBundle: WidgetBundle {
    var body: some Widget {
        PeriopSignalWidget()
        CaseTimerLiveActivity()
        EmergencyToolWidget()
        EmergencyGridWidget()
        if #available(iOS 18.0, *) {
            AclsControl()
            MtpControl()
            LastControl()
            MhControl()
        }
    }
}

#Preview(as: .systemMedium) {
    PeriopSignalWidget()
} timeline: {
    FeedEntry(date: .now, post: .sample, newThisWeek: 4, isPlaceholder: false)
}
