import XCTest
@testable import PeriopSignal

/// What launch, the feed's search and an edit in My Patient cost, the way 1.12 did it and the way 1.13 does. The class
/// name starts with Z so the timings land in the tail of the CI test summary ("FEED SPEED TEST" lines). A Debug build in
/// a CI simulator: read the ratios, not the milliseconds. Budgets are loose.
@MainActor
final class ZFeedSpeedTests: XCTestCase {
    private func ms(_ n: Int = 1, _ body: () throws -> Void) rethrows -> Double {
        let t = CFAbsoluteTimeGetCurrent()
        for _ in 0..<n { try body() }
        return (CFAbsoluteTimeGetCurrent() - t) * 1000 / Double(n)
    }
    private func f(_ v: Double) -> String { String(format: "%.2f", v) }

    /// The sample feed's posts under new ids, as many as the live feed has.
    private func livePosts() throws -> [Post] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "posts-sample", withExtension: "json"))
        let sample = try FeedLoader.decode(Data(contentsOf: url)).posts
        return (0..<220).map { i in var p = sample[i % sample.count]; p.id = "p\(i)"; return p }
    }

    func testLaunchDecoding() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reference", withExtension: "json"))
        let ref = try Data(contentsOf: url)
        let feed = try JSONEncoder().encode(Feed(name: "", generatedAt: "", posts: livePosts()))
        let r = try ms(3) { _ = try ReferenceLoader.decode(ref) }
        let p = try ms(3) { _ = try FeedLoader.decode(feed) }
        print("FEED SPEED TEST launch decoding: reference.json \(f(r)) ms, feed (\(feed.count / 1024) KB) \(f(p)) ms; 1.12 did \(f(2 * r + p)) ms on the main thread, 1.13 none")
    }

    func testFeedAndReferenceSearch() throws {
        let store = PostStore()
        store.clearFilters(); store.hiddenTopics = []
        defer { store.clearFilters() }
        let posts = try livePosts()
        store.inject(posts)
        let keys = ["c", "ce", "cef", "cefa", "cefaz"]
        let old = ms(5) { for q in keys { for _ in 0..<2 { _ = posts.filter { $0.searchText.contains(q) } } } } / Double(keys.count)
        store.query = "x"; _ = store.filtered   // the texts are made once
        let new = ms(5) { for q in keys { store.query = q; for _ in 0..<2 { _ = store.filtered } } } / Double(keys.count)
        print("FEED SPEED TEST feed search: \(f(old)) ms a keystroke in 1.12 (2 filters a redraw), \(f(new)) ms in 1.13")
        XCTAssertLessThan(new, old)
    }

    func testTimerCheckOnEveryEdit() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reference", withExtension: "json"))
        let data = try XCTUnwrap(ReferenceLoader.decode(Data(contentsOf: url)).caseTimers)
        let r = PatientRecord()
        let idle = ms(200) { _ = CaseTimerSchedule.items((0..<4).map { (id: UUID(), label: "Case \($0)", record: r) }, data: data) }
        print("FEED SPEED TEST timer check for an edit with no timer running, 4 cases: \(f(idle)) ms in 1.12, skipped in 1.13")
    }

    func testDateText() {
        let d = Date()
        let old = ms(200) {
            let x = DateFormatter(); x.calendar = .current; x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = "HH:mm"; _ = x.string(from: d)
        }
        _ = PatientDates.clock(d)
        let new = ms(200) { _ = PatientDates.clock(d) }
        print("FEED SPEED TEST one clock time: \(String(format: "%.4f", old)) ms with a new formatter, \(String(format: "%.4f", new)) ms with the kept one")
    }
}
