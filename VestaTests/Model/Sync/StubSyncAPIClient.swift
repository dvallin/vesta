import Combine
import Foundation

@testable import Vesta

/// Test double for SyncAPIClient: records pushed DTOs and returns canned pulls.
final class StubSyncAPIClient: SyncAPIClient {
    private(set) var syncedDTOs: [[String: Any]] = []
    var syncError: Error?
    var entitiesToReturn: [String: [[String: Any]]] = [:]
    private(set) var fetchCallCount = 0
    /// Removals the real-time listener should deliver, mimicking a friend unsharing or
    /// deleting an entity.
    var removalsToEmit: [SyncRemoval] = []
    private(set) var emittedRemovals: [SyncRemoval] = []
    /// Hook executed inside `syncEntities` while the push is "in flight" —
    /// used to simulate local edits racing with a push.
    var onSyncEntities: (() -> Void)?
    /// The removal callback handed to `subscribeToEntityUpdates`.
    var onRemoval: (([SyncRemoval]) -> Void)?

    func syncEntities(dtos: [[String: Any]]) async throws {
        onSyncEntities?()
        if let syncError { throw syncError }
        syncedDTOs.append(contentsOf: dtos)
    }

    func fetchUpdatedEntities(userId: String) async throws -> [String: [[String: Any]]] {
        fetchCallCount += 1
        return entitiesToReturn
    }

    func subscribeToEntityUpdates(
        for userId: String,
        onUpdate: @escaping ([String: [[String: Any]]]) -> Void,
        onRemoval: @escaping ([SyncRemoval]) -> Void
    ) -> AnyCancellable {
        self.onRemoval = onRemoval
        return AnyCancellable { [weak self] in self?.onRemoval = nil }
    }

    /// Drives the removal callback the way the Firestore listener would.
    func emitRemovals() {
        guard !removalsToEmit.isEmpty else { return }
        emittedRemovals.append(contentsOf: removalsToEmit)
        onRemoval?(removalsToEmit)
        removalsToEmit = []
    }
}
