import Foundation

/// A saved copy of a file on the website, with the server's version tag (ETag) beside it, so the next check can ask
/// "has it changed since this one?" and get an empty answer (HTTP 304) when it has not. The app checks posts.json and
/// reference.json at every launch, and the widget every few hours; nearly all of those checks find nothing new.
struct SavedDownload {
    enum Outcome {
        /// The saved copy is still what the server has.
        case unchanged
        case changed(Data, tag: String?)
    }

    typealias Transport = (URLRequest) async throws -> (Data, URLResponse)

    let remote: URL
    /// The saved copy.
    let file: URL
    /// The tag of the saved copy: only ever there when `file` holds the bytes the server sent with it.
    var tagFile: URL { file.appendingPathExtension("etag") }

    static func inApplicationSupport(_ name: String, remote: URL) -> SavedDownload {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return SavedDownload(remote: remote, file: dir.appendingPathComponent(name))
    }

    var data: Data? { try? Data(contentsOf: file) }

    var tag: String? {
        guard FileManager.default.fileExists(atPath: file.path), let t = try? String(contentsOf: tagFile, encoding: .utf8), !t.isEmpty else { return nil }
        return t
    }

    var date: Date? { (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date }

    /// Asks the server for the file. With `holdsCopy` (the caller has read the saved copy) an unchanged file is not
    /// downloaded again, and one that comes back with the same bytes under a new tag (every publish of the website
    /// changes the tags) counts as unchanged.
    func check(holdsCopy: Bool, transport: Transport = { try await URLSession.shared.data(for: $0) }) async throws -> Outcome {
        var comps = URLComponents(url: remote, resolvingAgainstBaseURL: false)!
        // Past the caches between the phone and GitHub Pages.
        comps.queryItems = [URLQueryItem(name: "v", value: String(Int(Date().timeIntervalSince1970)))]
        var req = URLRequest(url: comps.url!)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = 25
        if holdsCopy, let tag { req.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (body, response) = try await transport(req)
        let http = response as? HTTPURLResponse
        if holdsCopy, http?.statusCode == 304 { return .unchanged }
        if let http, !(200...299).contains(http.statusCode) { throw URLError(.badServerResponse) }
        let newTag = http?.value(forHTTPHeaderField: "ETag")
        if holdsCopy, body == data {
            saveTag(newTag)
            return .unchanged
        }
        return .changed(body, tag: newTag)
    }

    /// Keeps a copy the caller could read. The old tag goes first, so a tag never stands beside bytes it is not for.
    func save(_ data: Data, tag: String?) {
        try? FileManager.default.removeItem(at: tagFile)
        do { try data.write(to: file, options: .atomic) } catch { return }
        saveTag(tag)
    }

    private func saveTag(_ tag: String?) {
        guard let tag, !tag.isEmpty else { return }
        try? tag.write(to: tagFile, atomically: true, encoding: .utf8)
    }
}

/// Fetches and caches posts.json for the app (the widget keeps only what it draws: WidgetDigest).
enum FeedLoader {
    static let siteURL = URL(string: "https://periopsignal.github.io/PeriopSignal/")!
    static let feedURL = URL(string: "https://periopsignal.github.io/PeriopSignal/posts.json")!

    /// Application Support/posts.json.
    static var saved: SavedDownload { .inApplicationSupport("posts.json", remote: feedURL) }

    static func decode(_ data: Data) throws -> Feed {
        try JSONDecoder().decode(Feed.self, from: data)
    }

    /// The feed when it differs from the saved copy (which it then replaces), nil when it does not. Pass `holdsCopy`
    /// only when the saved copy has been read. Runs off the main thread.
    static func update(holdsCopy: Bool, saved: SavedDownload = FeedLoader.saved,
                       transport: SavedDownload.Transport = { try await URLSession.shared.data(for: $0) }) async throws -> Feed? {
        switch try await saved.check(holdsCopy: holdsCopy, transport: transport) {
        case .unchanged: return nil
        case .changed(let data, let tag):
            let feed = try decode(data)
            saved.save(data, tag: tag)
            return feed
        }
    }

    /// The saved copy, read and decoded off the main thread.
    static func loadCached() async -> Feed? {
        guard let data = saved.data else { return nil }
        return try? decode(data)
    }

    static var cacheDate: Date? { saved.date }
}

/// What the widget draws, worked out when the feed changes and kept in place of the feed: the paper it shows, and the
/// publication dates "N this week" is counted from.
struct WidgetDigest: Codable {
    var post: Post?
    var dates: [String]

    init(feed: Feed) {
        let posts = feed.posts.sorted { ($0.date, $0.addedAt) > ($1.date, $1.addedAt) }
        // Newest landmark paper; fall back to the newest post of any kind.
        post = posts.first(where: \.isLandmark) ?? posts.first
        // More than a week's worth: the count is taken again each day, also when the feed has not changed.
        dates = posts.prefix(200).map(\.date)
    }

    func newThisWeek(now: Date = Date()) -> Int {
        let weekAgo = PSDate.formatter.string(from: Calendar.current.date(byAdding: .day, value: -7, to: now) ?? now)
        return dates.filter { $0 >= weekAgo }.count
    }
}
