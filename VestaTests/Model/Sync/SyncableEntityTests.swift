import Foundation
import XCTest

@testable import Vesta

/// Tests for the dirty-tracking semantics shared by all SyncableEntity implementations:
/// `lastDirtiedAt` records when an entity was last modified locally so that a push
/// can avoid clearing the dirty flag of an entity that was edited mid-flight.
class SyncableEntityTests: XCTestCase {

    private func makeSyncedTodo() -> TodoItem {
        let todo = Fixtures.todoItem(title: "Test", details: "Details")
        todo.markAsSynced()
        return todo
    }

    func testMarkAsDirtySetsLastDirtiedAt() {
        let todo = makeSyncedTodo()
        XCTAssertNil(todo.lastDirtiedAt)

        let before = Date()
        todo.markAsDirty()
        let after = Date()

        XCTAssertTrue(todo.dirty)
        XCTAssertNotNil(todo.lastDirtiedAt)
        XCTAssertGreaterThanOrEqual(todo.lastDirtiedAt!, before)
        XCTAssertLessThanOrEqual(todo.lastDirtiedAt!, after)
    }

    func testMarkAsSyncedIfNotDirtiedSinceClearsWhenNotReDirtied() {
        let todo = makeSyncedTodo()
        let pushStart = Date()
        todo.dirty = true
        todo.lastDirtiedAt = pushStart.addingTimeInterval(-1)  // edited before the snapshot

        todo.markAsSynced(ifNotDirtiedSince: pushStart)

        XCTAssertFalse(todo.dirty)
    }

    func testMarkAsSyncedIfNotDirtiedSincePreservesWhenReDirtied() {
        let todo = makeSyncedTodo()
        let pushStart = Date()
        todo.dirty = true
        todo.lastDirtiedAt = pushStart.addingTimeInterval(1)  // edited after the snapshot

        todo.markAsSynced(ifNotDirtiedSince: pushStart)

        XCTAssertTrue(todo.dirty)
    }

    func testMarkAsSyncedIfNotDirtiedSinceClearsWhenNeverDirtied() {
        // Legacy entities (created before lastDirtiedAt existed) have no timestamp;
        // they must not be re-pushed forever.
        let todo = makeSyncedTodo()
        todo.dirty = true
        todo.lastDirtiedAt = nil

        todo.markAsSynced(ifNotDirtiedSince: Date())

        XCTAssertFalse(todo.dirty)
    }

    func testMarkAsSyncedStillClearsUnconditionally() {
        // The pull path clears dirty regardless of lastDirtiedAt: pulled data IS
        // the server state.
        let todo = makeSyncedTodo()
        todo.markAsDirty()

        todo.markAsSynced()

        XCTAssertFalse(todo.dirty)
    }
}
