import XCTest
@testable import PeriopSignal

/// 1.14: the sync rules, on the same cases as the website's (tools/account-sync-cases.json).
@MainActor
final class AccountSyncTests: XCTestCase {
    private struct Cases: Decodable {
        struct Stamp: Decodable { var name: String; var known: AccountSync.Items; var here: [String: Raw]; var out: AccountSync.Items }
        struct Merge: Decodable { var name: String; var a: AccountSync.Items; var b: AccountSync.Items; var out: AccountSync.Items }
        struct Join: Decodable { var name: String; var remote: AccountSync.Items; var here: [String: Raw]; var out: AccountSync.Items }
        struct During: Decodable { var name: String; var items: AccountSync.Items; var before: [String: Raw]; var after: [String: Raw]; var out: AccountSync.Items }
        var now: Int64
        var stamp: [Stamp], merge: [Merge], join: [Join], during: [During]
        var keys: [[String]]
    }
    private struct Raw: Decodable {
        var value: AccountSync.Value
        init(from d: Decoder) throws {
            let c = try d.singleValueContainer()
            if let n = try? c.decode(Int.self) { value = .flag(n) } else { value = .text(try c.decode(String.self)) }
        }
    }
    private func cases() throws -> Cases {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "account-sync-cases", withExtension: "json"))
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    func testTheRulesAreTheWebsites() throws {
        let c = try cases()
        for t in c.stamp { XCTAssertEqual(AccountSync.stamp(t.known, t.here.mapValues(\.value), now: c.now), t.out, t.name) }
        for t in c.merge {
            XCTAssertEqual(AccountSync.merge(t.a, t.b, now: c.now), t.out, t.name)
            XCTAssertEqual(AccountSync.merge(t.b, t.a, now: c.now), t.out, t.name)
        }
        for t in c.join { XCTAssertEqual(AccountSync.join(t.remote, t.here.mapValues(\.value), now: c.now), t.out, t.name) }
        for t in c.during { XCTAssertEqual(AccountSync.during(t.items, before: t.before.mapValues(\.value), after: t.after.mapValues(\.value), now: c.now), t.out, t.name) }
        // The app's side of each tool name is a tool the app has.
        for k in c.keys { XCTAssertNotNil(RefRoute(key: k[1]), k[1]) }
    }

    func testOnlyWellFormedItemsAreTaken() throws {
        let d = Data(#"{"s:a":[1,5],"s:b":["x",5],"z:q":[1,5],"n:a":[3,5],"n:b":["t",5],"r:c":1}"#.utf8)
        XCTAssertEqual(AccountSync.clean(d), ["s:a": .init(.flag(1), 5), "n:b": .init(.text("t"), 5)])
        XCTAssertTrue(AccountSync.clean(Data("[1]".utf8)).isEmpty)
    }

    func testItemsAreWrittenAsTheWebsiteReadsThem() throws {
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        XCTAssertEqual(String(decoding: try e.encode(["n:a": AccountSync.Item(.text("x"), 1_800_000_000_000), "s:a": .init(.flag(1), 5)]), as: UTF8.self), #"{"n:a":["x",1800000000000],"s:a":[1,5]}"#)
    }

    func testThereIsNoSignInUntilItIsSetUp() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "reference", withExtension: "json"))
        // Null until docs/ACCOUNTS.md is done; then it has to be complete.
        if let set = try JSONDecoder().decode(ReferenceBundle.self, from: Data(contentsOf: url)).account { XCTAssertTrue(set.usable) }
        XCTAssertFalse(AccountConfig(apiKey: "", projectId: "p", appleSignIn: true).usable)
        XCTAssertFalse(AccountConfig(apiKey: "k", projectId: "p", appleSignIn: nil, googleClientID: "g").usable, "Google is not offered without Apple")
    }

    func testGoogleSendsTheReaderBackToTheReversedClient() {
        XCTAssertEqual(WebSignIn.scheme("123-abc.apps.googleusercontent.com"), "com.googleusercontent.apps.123-abc")
        XCTAssertEqual(WebSignIn.escape("a+b/c=="), "a%2Bb%2Fc%3D%3D")
    }
}
