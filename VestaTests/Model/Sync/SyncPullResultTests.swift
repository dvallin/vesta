import Foundation
import XCTest

@testable import Vesta

/// Tests the completeness and cursor rules of a pull across independently-read scopes.
///
/// The pull reads several independent slices of the backend (your own user document,
/// your own entities, and one pair of reads per friend). The watermark is a single
/// shared value, so "one slice failed" is not a partial success — it is a pull that
/// must not move the watermark at all. Encoding that rule in a value type is what
/// stops a failed read from silently skipping entities forever.
final class SyncPullResultTests: XCTestCase {

    private struct ReadFailure: Error, Equatable {
        let scope: SyncScope
    }

    private static func date(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    // MARK: - Completeness

    func testPullWithEveryScopeSucceededIsComplete() {
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownUserDocument(userId: "me"), changes: [:], highWaterMark: Self.date(100)),
            .init(scope: .ownEntities(userId: "me"), changes: [:], highWaterMark: Self.date(100)),
        ])

        XCTAssertTrue(pull.isComplete)
        XCTAssertTrue(pull.failedScopes.isEmpty)
    }

    func testPullWithOneFailedScopeIsNotComplete() {
        let failing: SyncScope = .friendSharedEntities(friendId: "bob")
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownUserDocument(userId: "me"), changes: [:], highWaterMark: Self.date(100)),
            .init(scope: .ownEntities(userId: "me"), changes: [:], highWaterMark: Self.date(100)),
            .init(
                scope: .friendSharedEntities(friendId: "bob"), changes: [:],
                highWaterMark: nil, failure: ReadFailure(scope: failing)),
        ])

        XCTAssertFalse(
            pull.isComplete,
            "A pull with a failed scope reports success with a hole in it, which is exactly "
                + "what lets the watermark move past the entities that never arrived."
        )
        XCTAssertEqual(pull.failedScopes, [failing])
    }

    // MARK: - Cursor safety

    func testIncompletePullYieldsNoNewCursor() {
        let current = Self.date(50)
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownUserDocument(userId: "me"), changes: [:], highWaterMark: Self.date(900)),
            .init(
                scope: .friendSharedEntities(friendId: "bob"), changes: [:],
                highWaterMark: nil, failure: ReadFailure(scope: .friendSharedEntities(friendId: "bob"))),
        ])

        XCTAssertNil(
            pull.safeCursor(after: current),
            "The watermark must not advance while any scope is unresolved, or the entities "
                + "behind the failed scope fall outside every future query window."
        )
    }

    func testCompletePullYieldsTheEarliestHighWaterMarkAcrossScopes() {
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownUserDocument(userId: "me"), changes: [:], highWaterMark: Self.date(900)),
            .init(scope: .ownEntities(userId: "me"), changes: [:], highWaterMark: Self.date(700)),
            .init(scope: .friendSharedEntities(friendId: "bob"), changes: [:], highWaterMark: Self.date(800)),
        ])

        XCTAssertEqual(
            pull.safeCursor(after: Self.date(50))?.timeIntervalSince1970,
            700,
            "The cursor must be the earliest high-water mark, so no scope is assumed to have "
                + "caught up past a sibling scope's newest observation."
        )
    }

    /// The regression this design exists for: our own user document is always included
    /// in the results regardless of the watermark, and an invite handshake bumps its
    /// `lastModified`. Taking the maximum across scopes therefore let one
    /// watermark-ignoring document drag the cursor past entities that had not arrived.
    func testNewestDocumentInOneScopeCannotDragCursorPastASlowerScope() {
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownUserDocument(userId: "me"), changes: [:], highWaterMark: Self.date(5_000)),
            .init(scope: .ownEntities(userId: "me"), changes: [:], highWaterMark: Self.date(700)),
        ])

        XCTAssertEqual(
            pull.safeCursor(after: Self.date(50))?.timeIntervalSince1970,
            700,
            "A single scope's fresher document must not move the shared watermark past what "
                + "the other scopes have actually caught up to."
        )
    }

    func testScopeWithNoNewDocumentsDoesNotHoldTheCursorBack() {
        // A scope that returned nothing already proved there is nothing above the
        // window we covered, so it must not pin the watermark to its own (absent) mark.
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownEntities(userId: "me"), changes: [:], highWaterMark: Self.date(700)),
            .init(scope: .friendSharedEntities(friendId: "bob"), changes: [:], highWaterMark: nil),
        ])

        XCTAssertEqual(pull.safeCursor(after: Self.date(50))?.timeIntervalSince1970, 700)
    }

    func testPullThatObservedNothingAnywhereLeavesTheCursorWhereItIs() {
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownEntities(userId: "me"), changes: [:], highWaterMark: nil),
            .init(scope: .friendSharedEntities(friendId: "bob"), changes: [:], highWaterMark: nil),
        ])

        XCTAssertEqual(
            pull.safeCursor(after: Self.date(50))?.timeIntervalSince1970,
            50,
            "Nothing new anywhere means the watermark should stay put, not jump to now."
        )
    }

    func testCursorNeverMovesBackwards() {
        let current = Self.date(1_000)
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownUserDocument(userId: "me"), changes: [:], highWaterMark: Self.date(500)),
        ])

        XCTAssertEqual(
            pull.safeCursor(after: current)?.timeIntervalSince1970,
            current.timeIntervalSince1970,
            "A rewind would re-read history forever; apply is idempotent, but the read cost is not."
        )
    }

    // MARK: - Merging

    func testChangesFromEveryScopeAreMergedByEntityType() {
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownEntities(userId: "me"), changes: ["Recipe": [["uid": "r1"]]], highWaterMark: Self.date(700)),
            .init(scope: .friendSharedEntities(friendId: "bob"), changes: ["Recipe": [["uid": "r2"]]], highWaterMark: Self.date(700)),
        ])

        let recipes = pull.changes["Recipe"]?.compactMap { $0["uid"] as? String }
        XCTAssertEqual(recipes, ["r1", "r2"])
    }

    /// Data that did arrive should still be applied even when a sibling scope failed;
    /// only the watermark has to stay put. Dropping good data would turn a transient
    /// read failure into unnecessary user-visible staleness.
    func testChangesFromSuccessfulScopesSurviveAFailedScope() {
        let pull = SyncPullResult(scopeResults: [
            .init(scope: .ownEntities(userId: "me"), changes: ["Recipe": [["uid": "r1"]]], highWaterMark: Self.date(700)),
            .init(
                scope: .friendSharedEntities(friendId: "bob"), changes: [:],
                highWaterMark: nil, failure: ReadFailure(scope: .friendSharedEntities(friendId: "bob"))),
        ])

        XCTAssertFalse(pull.isComplete)
        XCTAssertNil(pull.safeCursor(after: Self.date(50)))
        XCTAssertEqual(pull.changes["Recipe"]?.count, 1, "Successful scopes must still contribute")
    }
}