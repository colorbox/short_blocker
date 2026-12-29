import XCTest

final class RuleDraftTests: XCTestCase {
    func testBuildNormalizesNewRule() throws {
        var draft = RuleDraft()
        draft.host = " WWW.Reddit.com "
        draft.path = "/r/all/"
        draft.caseInsensitivePath = true
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let rule = try draft.build(now: now).get()
        XCTAssertEqual(rule.host, "www.reddit.com")
        XCTAssertEqual(rule.path, "/r/all")
        XCTAssertTrue(rule.caseInsensitivePath)
        XCTAssertEqual(rule.createdAt, now)
        XCTAssertEqual(rule.updatedAt, now)
    }

    func testEditingKeepsIdentityAndCreationDate() throws {
        var original = youtubeShortsRule
        original.presetID = "youtube-shorts"
        var draft = RuleDraft(editing: original)
        XCTAssertTrue(draft.isEditing)
        draft.match = .exact
        draft.isEnabled = false

        let rule = try draft.build(now: original.createdAt.addingTimeInterval(60)).get()
        XCTAssertEqual(rule.id, original.id)
        XCTAssertEqual(rule.createdAt, original.createdAt)
        XCTAssertEqual(rule.presetID, "youtube-shorts")
        XCTAssertEqual(rule.match, .exact)
        XCTAssertFalse(rule.isEnabled)
        XCTAssertGreaterThan(rule.updatedAt, original.updatedAt)
    }

    /// 未入力の項目は、開いた直後からエラーにしない。入力済みの項目だけを指摘する。
    func testMessagesOnlyForFilledFields() {
        var draft = RuleDraft()
        XCTAssertNil(draft.message(for: .host))
        XCTAssertNil(draft.message(for: .path))
        if case .success = draft.build() { XCTFail("空のまま保存できてしまう") }

        draft.host = "bad host"
        XCTAssertNotNil(draft.message(for: .host))
        XCTAssertNil(draft.message(for: .path))

        draft.host = "example.com"
        draft.path = "no-slash"
        XCTAssertNil(draft.message(for: .host))
        XCTAssertNotNil(draft.message(for: .path))
    }

    func testPathCandidatesPreferTheBroadestScope() {
        XCTAssertEqual(RuleDraft.pathCandidates(for: "/shorts/abc123"), ["/shorts", "/shorts/abc123"])
        XCTAssertEqual(RuleDraft.pathCandidates(for: "/a/b/c"), ["/a", "/a/b", "/a/b/c"])
        XCTAssertEqual(RuleDraft.pathCandidates(for: "/shorts"), ["/shorts"])
        XCTAssertEqual(RuleDraft.pathCandidates(for: "/"), ["/"])
        XCTAssertEqual(RuleDraft.pathCandidates(for: "/shorts/"), ["/shorts", "/shorts/"])
    }
}
