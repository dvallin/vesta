import Foundation
import SwiftData

/// A document that left a snapshot's result set.
///
/// Firestore reports `.removed` both when a document is deleted and when it stops
/// matching the query. The friend queries are filtered on `isShared == true`, so a friend
/// unsharing an entity produces a removal — which is why this carries the scope it came
/// from and not just an identifier.
struct SyncRemoval: Hashable {
    var entityType: String
    var uid: String
    /// The scope the document disappeared from, when the listener knows it.
    var scope: SyncScope?

    init(entityType: String, uid: String, scope: SyncScope? = nil) {
        self.entityType = entityType
        self.uid = uid
        self.scope = scope
    }
}

/// What should happen to the local copy.
enum SyncRemovalAction: Equatable {
    /// The entity is no longer visible to us: drop the local copy.
    case deleteLocalCopy
    /// Our own trash lifecycle owns this row; leave it for the user to restore.
    case leaveInPlace
    /// Nothing local matched.
    case unknownEntity
}

/// Named facts about the removal rule, so it reads as a rule rather than as scattered
/// conditionals inside the resolver.
enum SyncRemovalRule {
    /// Whether a removal we attribute to our own account is a trash-lifecycle event.
    ///
    /// Our own entities only leave the listener's result set because they were hard
    /// deleted, which `CleanupService` performs after the 30-day window — not something
    /// the apply path should do on the spot.
    static let isOwnTrashLifecycle = true

    /// Whether an entity we do not own must stop being shown when it disappears.
    ///
    /// A friend unsharing or deleting an entity has to take effect here; keeping the copy
    /// is exactly what left ghost entities on devices with no error anywhere.
    static let foreignEntityMustBeDropped = true

    /// Whether the signed-in user's own record is managed by the account lifecycle.
    static let userRecordsAreAccountScoped = true
}

/// Applies removals to the local store.
@MainActor
struct SyncRemovalResolver {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func resolve(_ removal: SyncRemoval, currentUser: User) -> SyncRemovalAction {
        // The signed-in user's own record is managed by the account lifecycle, and a
        // friend's record by their account deletion; neither is an entity removal.
        guard removal.entityType != "User" else { return .leaveInPlace }

        guard
            let entity: (any PersistentModel & SyncableEntity) = fetchEntity(
                type: removal.entityType, uid: removal.uid)
        else {
            return .unknownEntity
        }

        if entity.owner?.uid == currentUser.uid {
            return SyncRemovalRule.isOwnTrashLifecycle ? .leaveInPlace : .deleteLocalCopy
        }

        guard SyncRemovalRule.foreignEntityMustBeDropped else { return .leaveInPlace }

        modelContext.delete(entity)
        return .deleteLocalCopy
    }

    /// Commits pending removals.
    ///
    /// Deletions in SwiftData are staged until the context is saved, so callers assert
    /// against the store only after this runs. `SyncService` commits the whole batch once
    /// rather than per removal.
    func commit() throws {
        if modelContext.hasChanges {
            try modelContext.save()
        }
    }

    /// Looks up the entity across the synced types.
    ///
    /// The `entityType` discriminator is a string on the wire, so this is a small dispatch
    /// rather than a registry lookup; removals are only produced by the listeners, which
    /// already group by this name.
    private func fetchEntity(type: String, uid: String) -> (any PersistentModel & SyncableEntity)? {
        switch type {
        case "User":
            return fetch(User.self, uid)
        case "TodoItem":
            return fetch(TodoItem.self, uid)
        case "Recipe":
            return fetch(Recipe.self, uid)
        case "Meal":
            return fetch(Meal.self, uid)
        case "ShoppingListItem":
            return fetch(ShoppingListItem.self, uid)
        default:
            return nil
        }
    }

    private func fetch<T: PersistentModel & SyncableEntity>(
        _ type: T.Type, _ uid: String
    ) -> T? {
        try? modelContext.fetch(FetchDescriptor<T>()).first { $0.uid == uid }
    }
}