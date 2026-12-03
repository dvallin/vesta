import Foundation
import SwiftData
import XCTest

@testable import Vesta

/// Tests the rule that prevents a push acknowledgement from destroying a newer local
/// edit (bug 1).
///
/// Every entity processor used to end with an unconditional `markAsSynced()`. The
/// acknowledgement of our own push comes back through the same snapshot listener that
/// delivers genuine remote edits, so the processor applied the echoed payload over the
/// live entity and then cleared the dirty flag. An edit made while the push was in
/// flight was reverted *and* marked clean, so it was never re-pushed.
@MainActor
final class SyncConflictResolutionTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUpWithError() throws {
        container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = container.mainContext
    }

    override func tearDown() {
        context = nil
        container = nil
    }

    // MARK: - The decision rule

    func testOlderIncomingRevisionIsIgnored() {
        XCTAssertEqual(
            SyncConflictResolution.decide(incomingRevision: 1, localRevision: 2), .ignore)
    }

    func testEqualIncomingRevisionLeavesThePendingRevisionAlone() {
        XCTAssertEqual(
            SyncConflictResolution.decide(incomingRevision: 3, localRevision: 3),
            .applyKeepingPending(revision: 3))
    }

    func testStrictlyNewerIncomingRevisionIsApplied() {
        XCTAssertEqual(
            SyncConflictResolution.decide(incomingRevision: 5, localRevision: 3),
            .apply(revision: 5))
    }

    func testDocumentWithoutARevisionCannotBeCompared() {
        XCTAssertNil(
            SyncConflictResolution.revision(of: ["title": "x"]),
            "A document from a client that predates localRevision must read as "
                + "'cannot compare', not as revision 0."
        )
    }

    // MARK: - The regression: an echoed push must not revert a newer edit

    func testEchoOfAnInFlightPushDoesNotOverwriteANewerLocalEdit() {
        let user = Fixtures.createUser()
        context.insert(user)
        let todo = Fixtures.todoItem(title: "before", details: "d", owner: user)
        context.insert(todo)

        // The push carries revision 1 with the old title.
        let pushedRevision = todo.localRevision
        let pushedDTO = todo.toDTO()
        XCTAssertEqual(pushedDTO["title"] as? String, "before")

        // The user edits again while that push is in flight.
        todo.setTitle(title: "after", currentUser: user)
        XCTAssertGreaterThan(
            todo.localRevision, pushedRevision,
            "A second edit must produce a distinguishable revision."
        )
        XCTAssertTrue(todo.dirty)

        // The acknowledgement of the first push comes back through the listener.
        todo.markAsSynced(acknowledging: pushedRevision)

        XCTAssertEqual(
            todo.title, "after",
            "The newer edit must survive its own push being acknowledged."
        )
        XCTAssertTrue(
            todo.dirty,
            "The newer edit must still be pending, otherwise it is never re-pushed and is lost."
        )
    }

    func testAcknowledgingTheCurrentRevisionClearsThePendingState() {
        let user = Fixtures.createUser()
        context.insert(user)
        let todo = Fixtures.todoItem(title: "a", details: "d", owner: user)
        context.insert(todo)
        todo.markAsDirty()

        todo.markAsSynced(acknowledging: todo.localRevision)

        XCTAssertFalse(todo.dirty)
    }

    // MARK: - Applying an incoming document

    func testApplyingAStaleDocumentLeavesLocalStateUntouched() {
        let user = Fixtures.createUser()
        context.insert(user)
        let todo = Fixtures.todoItem(title: "local", details: "d", owner: user)
        context.insert(todo)
        todo.markAsDirty()  // revision 1
        todo.setTitle(title: "newer", currentUser: user)  // revision 2

        // A document that is behind what we have written arrives.
        let stale: [String: Any] = [
            "entityType": "TodoItem",
            "uid": todo.uid,
            "title": "stale",
            "details": "d",
            "localRevision": 1,
        ]
        let decision = todo.applyIfNewer(stale)

        XCTAssertEqual(decision, .ignore)
        XCTAssertEqual(todo.title, "newer", "A stale document must not be applied.")
        XCTAssertTrue(todo.dirty, "Applying a document must never clear the pending state.")
    }

    func testApplyingAnEchoOfOurOwnPushKeepsThePendingEditAndDoesNotOverwriteIt() {
        let user = Fixtures.createUser()
        context.insert(user)
        let todo = Fixtures.todoItem(title: "before", details: "d", owner: user)
        context.insert(todo)
        todo.markAsDirty()
        let pushedRevision = todo.localRevision
        let pushedDTO = todo.toDTO()

        todo.setTitle(title: "after", currentUser: user)

        // The processor receives the echo of what we pushed. It carries a revision
        // behind the local one, so it is ignored outright.
        let decision = todo.applyIfNewer(pushedDTO)

        XCTAssertEqual(decision, .ignore)
        XCTAssertEqual(
            todo.title, "after",
            "Applying our own echoed payload must not overwrite the newer local edit."
        )
        XCTAssertTrue(todo.dirty, "The pending edit must survive the echo.")
    }

    func testApplyingANewerDocumentUpdatesScalarsWithoutClearingPendingState() {
        let user = Fixtures.createUser()
        context.insert(user)
        let todo = Fixtures.todoItem(title: "local", details: "d", owner: user)
        context.insert(todo)
        todo.markAsDirty()

        let remoteRevision = todo.localRevision + 10
        let remote: [String: Any] = [
            "entityType": "TodoItem",
            "uid": todo.uid,
            "title": "remote",
            "details": "d",
            "localRevision": remoteRevision,
        ]
        let decision = todo.applyIfNewer(remote)

        XCTAssertEqual(decision, .apply(revision: remoteRevision))
        XCTAssertEqual(
            todo.localRevision, remoteRevision,
            "An applied document becomes the new local revision, so subsequent echoes of "
                + "our own pushes are recognised as stale."
        )
        XCTAssertEqual(todo.title, "remote")
        XCTAssertTrue(
            todo.dirty,
            "Only a push receipt may clear the pending state; the apply path must leave it."
        )
    }

    /// A legacy document with no revision cannot be compared, so it is applied but must
    /// not be treated as an acknowledgement.
    func testApplyingALegacyDocumentWithoutARevisionPreservesThePendingState() {
        let user = Fixtures.createUser()
        context.insert(user)
        let todo = Fixtures.todoItem(title: "local", details: "d", owner: user)
        context.insert(todo)
        todo.markAsDirty()

        let legacy: [String: Any] = [
            "entityType": "TodoItem",
            "uid": todo.uid,
            "title": "from older client",
            "details": "d",
        ]
        todo.applyIfNewer(legacy)

        XCTAssertEqual(todo.title, "from older client")
        XCTAssertTrue(todo.dirty, "A document with no revision must never acknowledge a push.")
    }

    // MARK: - Revision monotonicity

    func testEveryLocalMutationBumpsTheRevision() {
        let user = Fixtures.createUser()
        context.insert(user)
        let todo = Fixtures.todoItem(title: "a", details: "d", owner: user)
        context.insert(todo)

        let start = todo.localRevision
        todo.setTitle(title: "b", currentUser: user)
        let afterFirst = todo.localRevision
        todo.setTitle(title: "c", currentUser: user)
        let afterSecond = todo.localRevision

        XCTAssertGreaterThan(afterFirst, start)
        XCTAssertGreaterThan(
            afterSecond, afterFirst,
            "Revisions must be strictly increasing, otherwise an echo of the first edit "
                + "cannot be told apart from the second."
        )
    }

    func testEntityCreatedFromARemoteDocumentIsNotPendingAPush() {
        let user = Fixtures.createUser()
        context.insert(user)
        let todo = Fixtures.todoItem(title: "from another device", details: "d", owner: user)
        context.insert(todo)
        XCTAssertTrue(todo.dirty, "A locally created entity starts pending")

        todo.markAsCreatedFromRemote(revision: 4)

        XCTAssertFalse(
            todo.dirty,
            "A row built from a remote document is not a local edit; pushing it back "
                + "would be a pointless round trip."
        )
        XCTAssertEqual(todo.localRevision, 4)
        XCTAssertNil(todo.lastDirtiedAt)
    }

    func testEntityCreatedFromALegacyDocumentIsNotPendingAPush() {
        let todo = Fixtures.todoItem(title: "legacy", details: "d")
        context.insert(todo)

        todo.markAsCreatedFromRemote(revision: nil)

        XCTAssertFalse(todo.dirty)
        XCTAssertEqual(todo.localRevision, 0)
    }

    func testDTOCarriesTheCurrentRevision() {
        let todo = Fixtures.todoItem(title: "a", details: "d")
        todo.markAsDirty()

        XCTAssertEqual(todo.toDTO()["localRevision"] as? Int, todo.localRevision)
    }
}