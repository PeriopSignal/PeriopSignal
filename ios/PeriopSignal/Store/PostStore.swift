import Foundation
import Observation
import WidgetKit

/// Loads the feed (cache first, then network), keeps the filter state and derives the visible list.
@MainActor
@Observable
final class PostStore {
    private(set) var posts: [Post] = [] {
        didSet { derived = Derived() }
    }
    private(set) var generatedAt: String = ""
    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false
    private(set) var errorMessage: String?
    private(set) var loadedFromCache = false

    /// Injected at launch; drives the "For you" filter.
    var preferences: Preferences?

    // Filters
    var selectedTopics: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "ps.topics") ?? []) {
        didSet { UserDefaults.standard.set(Array(selectedTopics), forKey: "ps.topics") }
    }
    /// Topics struck through on the bar: their posts never show, whatever else is selected. Kept until tapped again.
    var hiddenTopics: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "ps.hiddenTopics") ?? []) {
        didSet { UserDefaults.standard.set(Array(hiddenTopics), forKey: "ps.hiddenTopics") }
    }
    var landmarkOnly = false
    var recentOnly = false
    var query = ""

    /// Posts added since the previous launch ("New" pill), like the site's last-visit marker.
    private(set) var newIDs: Set<String> = []
    private let lastSeenKey = "ps.lastSeenAddedAt"
    /// When the server last answered, changed or not, and whether the launch's own load is done.
    @ObservationIgnored private var lastCheck: Date?
    @ObservationIgnored private var launched = false
    /// The date of the saved copy the posts on screen came from. The background check (NotificationManager) can save a
    /// newer one while the app is asleep, and the server would then answer "not changed" for posts not shown yet.
    @ObservationIgnored private var shownCopy: Date?
    /// Worked out from `posts` once, when first asked for, and dropped when the posts change.
    @ObservationIgnored private var derived = Derived()

    private struct Derived {
        var searchTexts: [String]?
        var filtered: (key: FilterKey, posts: [Post])?
    }

    /// Everything the visible list depends on besides the posts.
    private struct FilterKey: Equatable {
        var query: String
        var cutoff: String
        var mine: Set<String>
        var selected: Set<String>
        var hidden: Set<String>
        var landmarkOnly: Bool
        var recentOnly: Bool
    }

    var forYouActive: Bool { (preferences?.forYou ?? false) && !(preferences?.myTopics.isEmpty ?? true) }
    /// Something narrows the feed to a choice (topics, This week, Landmark, a search, For you).
    var hasSelections: Bool { !selectedTopics.isEmpty || landmarkOnly || recentOnly || !query.isEmpty || forYouActive }
    /// Any filter, hidden topics included.
    var hasFilters: Bool { hasSelections || !hiddenTopics.isEmpty }

    /// All: clears the choices but keeps the hidden topics, which the reader set to keep out of the feed.
    func clearFilters() {
        selectedTopics = []; landmarkOnly = false; recentOnly = false; query = ""
        preferences?.forYou = false
    }

    enum TopicState { case off, selected, hidden }

    func topicState(_ id: String) -> TopicState {
        if hiddenTopics.contains(id) { return .hidden }
        return selectedTopics.contains(id) ? .selected : .off
    }

    /// A topic chip cycles: first tap selects it, the second hides it (struck through), the third clears it.
    func cycleTopic(_ id: String) {
        switch topicState(id) {
        case .off: selectedTopics.insert(id)
        case .selected: selectedTopics.remove(id); hiddenTopics.insert(id)
        case .hidden: hiddenTopics.remove(id)
        }
    }

    // MARK: Loading

    func loadInitial() async {
        if posts.isEmpty, await showSavedCopy() {
            loadedFromCache = true
            lastRefresh = shownCopy
        }
        await refresh()
        markSeen()
        launched = true
    }

    /// Back in the app after a while: iOS can keep it in memory for days, and new papers used to wait for the next
    /// launch or a pull. Asks at most once an hour; most answers are "not changed".
    func refreshIfStale(now: Date = Date()) async {
        guard launched, now.timeIntervalSince(lastCheck ?? .distantPast) > 3600 else { return }
        await refresh()
        markSeen()
    }

    /// Shows the saved copy, unless it is the one on screen already.
    @discardableResult private func showSavedCopy() async -> Bool {
        let date = FeedLoader.cacheDate
        guard date != nil, date != shownCopy, let feed = await FeedLoader.loadCached() else { return false }
        shownCopy = date
        apply(feed)
        return true
    }

    func refresh() async {
        if isRefreshing { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            await showSavedCopy()
            let changed = try await FeedLoader.update(holdsCopy: shownCopy != nil)
            lastRefresh = Date()
            lastCheck = lastRefresh
            loadedFromCache = false
            errorMessage = nil
            if let changed {
                shownCopy = FeedLoader.cacheDate
                apply(changed)
                WidgetCenter.shared.reloadAllTimelines()
            } else {
                markNew()
            }
            // Off the refresh path: Spotlight can be slow to answer and must never hold up the feed.
            let snapshot = posts
            Task.detached(priority: .utility) { await SpotlightIndexer.indexIfNeeded(snapshot) }
        } catch {
            errorMessage = posts.isEmpty
                ? "Couldn’t load the feed. Check your connection and pull to retry."
                : "Showing the last copy saved on this phone."
        }
    }

    private func apply(_ feed: Feed) {
        // Same order as the website: newest arrival first, then publication date, then impact.
        posts = feed.posts.sorted { ($0.addedAt, $0.date, $0.impact) > ($1.addedAt, $1.date, $1.impact) }
        generatedAt = feed.generatedAt
        markNew()
    }

    private func markNew() {
        let lastSeen = UserDefaults.standard.string(forKey: lastSeenKey) ?? ""
        let new = lastSeen.isEmpty ? [] : Set(posts.filter { $0.addedAt > lastSeen }.map(\.id))
        if new != newIDs { newIDs = new }
    }

    #if DEBUG
    /// Test hook: load posts directly.
    func inject(_ list: [Post]) { apply(Feed(name: "test", generatedAt: "", posts: list)) }
    #endif

    /// Remember the newest addedAt so the next launch can mark what arrived in between.
    private func markSeen() {
        guard let newest = posts.map(\.addedAt).max() else { return }
        UserDefaults.standard.set(newest, forKey: lastSeenKey)
    }

    // MARK: Derived

    var weekAgo: String { PSDate.daysAgo(7) }

    var publishedThisWeek: Int {
        let cutoff = weekAgo
        return posts.filter { $0.date >= cutoff }.count
    }

    var addedThisWeek: [Post] {
        let cutoff = weekAgo
        return posts.filter { $0.addedAt >= cutoff }
    }

    var landmarkCount: Int { posts.filter(\.isLandmark).count }

    func topicCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for p in posts { for t in p.topics { counts[t, default: 0] += 1 } }
        return counts
    }

    /// Posts in the reader's topics (everything when no topics are chosen).
    var forYouPosts: [Post] {
        guard let mine = preferences?.myTopics, !mine.isEmpty else { return posts }
        return posts.filter { !mine.isDisjoint(with: $0.topics) }
    }

    var forYouCount: Int { forYouPosts.count }

    var filtered: [Post] {
        // The feed asks for this several times in one redraw: the last answer stands while nothing it depends on changed.
        // (Reading the key and `posts` here is also what makes a view that asks redraw when one of them changes.)
        let all = posts
        let key = FilterKey(query: query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), cutoff: weekAgo,
                            mine: forYouActive ? (preferences?.myTopics ?? []) : [], selected: selectedTopics, hidden: hiddenTopics,
                            landmarkOnly: landmarkOnly, recentOnly: recentOnly)
        if let last = derived.filtered, last.key == key { return last.posts }
        let texts = key.query.isEmpty ? [] : searchTexts
        var out: [Post] = []
        for (i, p) in all.enumerated() {
            if key.landmarkOnly && !p.isLandmark { continue }
            if key.recentOnly && p.date < key.cutoff { continue }
            if !key.mine.isEmpty && key.mine.isDisjoint(with: p.topics) { continue }
            if !key.selected.isEmpty && key.selected.isDisjoint(with: p.topics) { continue }
            if !key.hidden.isEmpty && !key.hidden.isDisjoint(with: p.topics) { continue }
            if !key.query.isEmpty && !texts[i].contains(key.query) { continue }
            out.append(p)
        }
        derived.filtered = (key, out)
        return out
    }

    /// Each post's searchable text, in the order of `posts`.
    private var searchTexts: [String] {
        if let t = derived.searchTexts { return t }
        let t = posts.map(\.searchText)
        derived.searchTexts = t
        return t
    }

    /// The posts whose text holds `q` (lowercase), whatever the feed's filters are: the Reference tab's search.
    func matching(_ q: String) -> [Post] {
        zip(posts, searchTexts).filter { $0.1.contains(q) }.map(\.0)
    }

    func post(id: String) -> Post? { posts.first { $0.id == id } }

    var newestPost: Post? { posts.first }
    var newestLandmark: Post? { posts.first(where: \.isLandmark) }

    var generatedDate: Date? { ISO8601DateFormatter().date(from: generatedAt) }

    // MARK: Today

    /// The most recent batch the morning run added (all posts sharing the newest addedAt).
    var latestBatchDate: String { posts.map(\.addedAt).max() ?? "" }

    var latestBatch: [Post] {
        let d = latestBatchDate
        guard !d.isEmpty else { return [] }
        return posts.filter { $0.addedAt == d }.sorted { ($0.impact, $0.date) > ($1.impact, $1.date) }
    }

    var latestBatchIsToday: Bool { latestBatchDate == PSDate.today }

    /// Counts for the Sunday / Monday "this week" line.
    var weekSummary: (posts: Int, landmark: Int, topTopics: [(String, Int)]) {
        let week = addedThisWeek
        var counts: [String: Int] = [:]
        for p in week { for t in p.topics { counts[t, default: 0] += 1 } }
        let top = counts.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.prefix(3).map { ($0.key, $0.value) }
        return (week.count, week.filter(\.isLandmark).count, Array(top))
    }

    // MARK: Guidelines

    /// Guidelines and consensus statements grouped by society, then regulatory and safety notices.
    var guidelineGroups: [(society: String, posts: [Post])] {
        var groups: [String: [Post]] = [:]
        for p in posts where p.isGuidance {
            groups[p.society, default: []].append(p)
        }
        var out = groups.map { (society: $0.key, posts: $0.value) }
            .sorted { a, b in
                if a.society == "Other societies" { return false }
                if b.society == "Other societies" { return true }
                return (a.posts.count, b.society) > (b.posts.count, a.society)
            }
        let regulatory = posts.filter(\.isRegulatory)
        if !regulatory.isEmpty { out.append((society: "FDA & safety notices", posts: regulatory)) }
        return out
    }

    // MARK: Related

    /// Up to three posts that belong with this one: same trial, shared topics, same journal or kind.
    func related(to post: Post, limit: Int = 3) -> [Post] {
        let topics = Set(post.topics)
        let trial = post.trialName.trimmingCharacters(in: .whitespaces).lowercased()
        let words = Set(Self.keywords(post.headline))
        let halfYearAgo = PSDate.daysAgo(180)
        let scored: [(Post, Double)] = posts.compactMap { other in
            guard other.id != post.id else { return nil }
            var score = 0.0
            if !trial.isEmpty, other.trialName.lowercased() == trial { score += 10 }
            score += Double(topics.intersection(other.topics).count) * 2
            if other.journal == post.journal { score += 1 }
            if other.kind == post.kind { score += 0.5 }
            if other.isLandmark { score += 0.5 }
            // Shared distinctive words in the headline (drug names, procedures).
            score += Double(words.intersection(Self.keywords(other.headline)).count) * 1.5
            // Mild recency preference.
            if other.date >= halfYearAgo { score += 0.5 }
            return score >= 2 ? (other, score) : nil
        }
        return scored.sorted { ($0.1, $0.0.date) > ($1.1, $1.0.date) }.prefix(limit).map(\.0)
    }

    private static let stopWords: Set<String> = ["the", "and", "for", "with", "after", "before", "during", "versus", "from", "that", "this", "than", "into", "over", "under", "does", "not", "did", "are", "was", "were", "has", "have", "patients", "surgery", "trial", "study", "years", "year", "adults", "new", "first", "more", "less", "risk", "rate", "use", "per", "cardiac", "anesthesia", "anaesthesia", "care", "high", "low"]

    static func keywords(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 && !stopWords.contains($0) && Int($0) == nil }
    }
}
