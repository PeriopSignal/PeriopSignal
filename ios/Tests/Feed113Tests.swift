import XCTest
@testable import PeriopSignal

/// 1.13: the feed and the reference data are downloaded only when they changed, and the lists built from them once.
@MainActor
final class Feed113Tests: XCTestCase {
    private var dir: URL!
    private var file: SavedDownload!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = SavedDownload(remote: URL(string: "https://example.org/posts.json")!, file: dir.appendingPathComponent("posts.json"))
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func feedData(_ ids: [String]) -> Data {
        let posts = ids.map { #"{"id":"\#($0)","date":"2026-12-01","headline":"\#($0) headline"}"# }.joined(separator: ",")
        return Data(#"{"name":"t","generatedAt":"","posts":[\#(posts)]}"#.utf8)
    }

    /// Answers like GitHub Pages: 304 with no body when the tag sent is the one it has.
    private final class Server: @unchecked Sendable {
        var body: Data
        var tag: String
        var status = 200
        var sentTags: [String?] = []
        init(_ body: Data, tag: String) { self.body = body; self.tag = tag }

        func answer(_ r: URLRequest) -> (Data, URLResponse) {
            let sent = r.value(forHTTPHeaderField: "If-None-Match")
            sentTags.append(sent)
            let same = sent == tag && status == 200
            let http = HTTPURLResponse(url: r.url!, statusCode: same ? 304 : status, httpVersion: nil, headerFields: ["ETag": tag])!
            return (same ? Data() : body, http)
        }
    }

    private func update(_ s: Server, holdsCopy: Bool) async throws -> Feed? {
        try await FeedLoader.update(holdsCopy: holdsCopy, saved: file, transport: { s.answer($0) })
    }

    func testAnUnchangedFeedIsNotDownloadedAgain() async throws {
        let s = Server(feedData(["a"]), tag: "W/\"1\"")
        let first = try await update(s, holdsCopy: false)
        XCTAssertEqual(first?.posts.map(\.id), ["a"])
        let second = try await update(s, holdsCopy: true)
        XCTAssertNil(second, "304: nothing new")
        XCTAssertEqual(s.sentTags, [nil, "W/\"1\""])
        s.body = feedData(["b", "a"]); s.tag = "W/\"2\""
        let third = try await update(s, holdsCopy: true)
        XCTAssertEqual(third?.posts.map(\.id), ["b", "a"])
        XCTAssertEqual(file.tag, "W/\"2\"")
        XCTAssertEqual(file.data, s.body)
    }

    /// Every publish of the website gives each file a new tag, changed or not.
    func testTheSameBytesUnderANewTagAreNotNew() async throws {
        let s = Server(feedData(["a"]), tag: "1")
        _ = try await update(s, holdsCopy: false)
        s.tag = "2"
        let again = try await update(s, holdsCopy: true)
        XCTAssertNil(again)
        XCTAssertEqual(file.tag, "2", "the next check is answered by the tag alone")
    }

    /// Nothing on screen (the saved copy is missing or unreadable): the whole feed is asked for, whatever tag is there.
    func testWithoutACopyTheTagIsNotSent() async throws {
        let s = Server(feedData(["a"]), tag: "1")
        _ = try await update(s, holdsCopy: false)
        let again = try await update(s, holdsCopy: false)
        XCTAssertEqual(again?.posts.count, 1)
        try FileManager.default.removeItem(at: file.file)
        XCTAssertNil(file.tag, "a tag without its file is not used")
    }

    func testABrokenAnswerKeepsTheSavedCopy() async throws {
        let good = feedData(["a"])
        let s = Server(good, tag: "1")
        _ = try await update(s, holdsCopy: false)
        s.body = Data("<html>".utf8); s.tag = "2"
        do { _ = try await update(s, holdsCopy: true); XCTFail("not a feed") } catch {}
        s.status = 503
        do { _ = try await update(s, holdsCopy: true); XCTFail("server error") } catch {}
        XCTAssertEqual(file.data, good)
        XCTAssertEqual(file.tag, "1")
    }

    // MARK: Lists

    private func post(_ id: String, _ headline: String, topics: [String] = ["general"], impact: Int = 1, date: String = "2026-12-01") -> Post {
        Post(id: id, date: date, journal: "Anesthesiology", jshort: "Anesth", kind: "RCT", topics: topics, headline: headline,
             summary: "", takeHome: [], deepDive: "", url: "", impact: impact, trialName: "", firstAuthor: "")
    }

    func testTheKeptListFollowsEveryFilterAndTheFeed() {
        let store = PostStore()
        store.clearFilters(); store.hiddenTopics = []
        defer { store.clearFilters(); store.hiddenTopics = [] }
        store.inject([post("1", "Cefazolin redosing", topics: ["cardiac"], impact: 3), post("2", "Sugammadex"), post("3", "Cefazolin in obesity")])
        XCTAssertEqual(Set(store.filtered.map(\.id)), ["1", "2", "3"])
        store.query = "Cefazolin "
        XCTAssertEqual(Set(store.filtered.map(\.id)), ["1", "3"])
        store.landmarkOnly = true
        XCTAssertEqual(store.filtered.map(\.id), ["1"])
        store.landmarkOnly = false
        store.hiddenTopics = ["cardiac"]
        XCTAssertEqual(store.filtered.map(\.id), ["3"])
        store.hiddenTopics = []
        store.selectedTopics = ["cardiac"]
        XCTAssertEqual(store.filtered.map(\.id), ["1"])
        store.selectedTopics = []
        XCTAssertEqual(store.matching("sugammadex").map(\.id), ["2"], "the Reference search ignores the feed's filters")
        // The same ids with new words (a corrected post): Post == compares ids only, so this must not rest on it.
        store.inject([post("1", "Vancomycin"), post("2", "Cefazolin, corrected"), post("3", "Cefazolin in obesity")])
        XCTAssertEqual(Set(store.filtered.map(\.id)), ["2", "3"])
        XCTAssertEqual(store.filtered.first { $0.id == "2" }?.headline, "Cefazolin, corrected")
    }

    func testTheWidgetKeepsOnlyWhatItDraws() throws {
        let day = { (n: Int) in PSDate.daysAgo(n) }
        let feed = Feed(name: "t", generatedAt: "", posts: [post("old", "Old landmark", impact: 3, date: day(40)), post("new", "New", date: day(1)),
                                                             post("mid", "Landmark", impact: 3, date: day(5))])
        let d = try JSONDecoder().decode(WidgetDigest.self, from: JSONEncoder().encode(WidgetDigest(feed: feed)))
        XCTAssertEqual(d.post?.id, "mid", "the newest landmark paper")
        XCTAssertEqual(d.post?.headline, "Landmark")
        XCTAssertEqual(d.newThisWeek(), 2)
        XCTAssertEqual(d.newThisWeek(now: Date().addingTimeInterval(4 * 86_400)), 1, "counted again on the day, also when the feed has not changed")
        XCTAssertNil(WidgetDigest(feed: Feed(name: "", generatedAt: "", posts: [])).post)
    }

    func testTheSpotlightStampIsTheSameInEveryLaunch() {
        let a = [post("1", "Cefazolin")]
        // A fixed value: a stamp that changes between launches would fail here.
        XCTAssertEqual(SpotlightIndexer.stamp([]), "2|0|cbf29ce484222325")
        XCTAssertEqual(SpotlightIndexer.stamp(a), SpotlightIndexer.stamp([post("1", "Cefazolin")]))
        XCTAssertNotEqual(SpotlightIndexer.stamp(a), SpotlightIndexer.stamp([post("1", "Cefazolin, corrected")]))
    }

    // MARK: Reference data

    private func bundle(_ revision: Int) throws -> ReferenceBundle {
        try ReferenceLoader.decode(Data(#"{"version":1,"updated":"2026-12-01","revision":\#(revision),"quickrefs":[]}"#.utf8))
    }

    func testWhichReferenceCopyIsShownAtLaunch() throws {
        let old = try bundle(1), new = try bundle(2)
        XCTAssertEqual(LocalReference(bundled: old, cached: new).shown?.revision, 2, "a newer download")
        XCTAssertEqual(LocalReference(bundled: new, cached: old).shown?.revision, 2, "an updated app")
        XCTAssertFalse(LocalReference(bundled: new, cached: new).cachedWins, "the built-in copy wins a tie")
        XCTAssertEqual(LocalReference(bundled: old, cached: nil).shown?.revision, 1)
        XCTAssertNil(LocalReference(bundled: nil, cached: nil).shown)
    }

    // MARK: Dates

    func testKeptFormattersFollowTheCalendarAndFormat() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        var tokyo = utc; tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let d = Date(timeIntervalSince1970: 1_798_000_000)   // 2026-12-23 04:26:40 UTC
        for _ in 0..<2 {
            XCTAssertEqual(PatientDates.dayTime(d, calendar: utc), "12/23/26 04:26")
            XCTAssertEqual(PatientDates.dayTime(d, calendar: tokyo), "12/23/26 13:26")
            XCTAssertEqual(PatientDates.clock(d, calendar: utc), "04:26")
        }
    }
}
