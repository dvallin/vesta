import Combine
import Foundation

/// Protocol defining the API operations required by the sync service
protocol SyncAPIClient {
    /// Synchronizes local entities to the backend
    /// - Parameter dtos: Array of entity dictionaries to sync
    func syncEntities(dtos: [[String: Any]]) async throws

    /// Fetches updated entities from the backend based on last sync time
    /// - Parameter userId: Current user's ID
    /// - Returns: Fetched entities keyed by entity type ("User", "TodoItem", ...)
    func fetchUpdatedEntities(userId: String) async throws -> [String: [[String: Any]]]

    /// Subscribes to real-time updates for a user's entities
    ///
    /// Removals are delivered alongside updates. They used to be dropped on the floor with
    /// a comment claiming they were handled elsewhere — they are not. Firestore reports
    /// `.removed` when a document is deleted *and* when it stops matching a query, and the
    /// friend queries are filtered on `isShared == true`, so a friend unsharing an entity
    /// arrives here as a removal. See `SyncRemoval`.
    ///
    /// - Parameters:
    ///   - userId: The ID of the user whose entities to subscribe to
    ///   - onUpdate: Called with the changed entities keyed by entity type.
    ///   - onRemoval: Called with documents that left the result set.
    /// - Returns: A cancellable object that, when cancelled, will unsubscribe from updates
    func subscribeToEntityUpdates(
        for userId: String,
        onUpdate: @escaping (_ entityData: [String: [[String: Any]]]) -> Void,
        onRemoval: @escaping (_ removals: [SyncRemoval]) -> Void
    ) -> AnyCancellable
}