import Foundation
import SwiftData

/// Sync conventions for DTO round-trips:
///
/// - `toDTO()` serializes the full document, including relationship-ID
///   projections (e.g. `mealIds`, `friendIds`, `categoryName`).
/// - `update(from:)` applies only scalar fields and embedded children.
///   Optional fields follow **absent key → preserve local value, explicit
///   null → clear** (`data.keys.contains` + `as?`), which keeps `merge: true`
///   pushes and legacy documents from clobbering local state.
/// - Relationship IDs are NOT read by `update(from:)` — entities cannot
///   resolve cross-entity references without services. The EntityProcessors
///   reconcile them (add/remove) after applying `update(from:)`.
/// - User documents are pushed with `friendIds`/invite arrays stripped; those
///   are mutated exclusively via the invite handshake (arrayUnion/arrayRemove)
///   to avoid clobbering concurrent remote writes.
protocol SyncableEntity: AnyObject {
    var uid: String { get set }
    var owner: User? { get set }
    var isShared: Bool { get set }
    var dirty: Bool { get set }
    var deletedAt: Date? { get set }
    var expireAt: Date? { get set }
    /// When the entity was last modified locally. Lets a push avoid clearing
    /// `dirty` on an entity that was edited again while the push was in flight.
    /// `nil` for entities persisted before this field existed.
    var lastDirtiedAt: Date? { get set }
    /// Monotonic counter of local mutations, carried to the backend on every push.
    ///
    /// Unlike `lastDirtiedAt` this is immune to clock resolution and to two writes inside
    /// the same millisecond, which is what lets the apply side tell an incoming document
    /// apart from an echo of our own push. Defaults to 0 for entities persisted before
    /// this field existed.
    var localRevision: Int { get set }

    func markAsDirty()
    func softDelete(currentUser: User)
    func restore(currentUser: User)

    /// Applies the scalars and embedded children of a remote document.
    ///
    /// Relationship-ID projections are deliberately *not* read here; the entity
    /// processors reconcile those after applying the scalars.
    func update(from data: [String: Any])

    func toDTO() -> [String: Any]
}

extension SyncableEntity {
    func markAsDirty() {
        self.dirty = true
        self.lastDirtiedAt = Date()
        self.localRevision += 1
    }

    func markAsSynced() {
        self.dirty = false
    }

    /// Clears `dirty` only if the entity has not been modified locally since
    /// `pushStart` (i.e. the pushed snapshot is still current). Entities without
    /// a `lastDirtiedAt` timestamp (legacy data) are always cleared.
    func markAsSynced(ifNotDirtiedSince pushStart: Date) {
        guard let dirtiedAt = lastDirtiedAt, dirtiedAt >= pushStart else {
            self.dirty = false
            return
        }
    }

    /// Clears `dirty` only when the revision being acknowledged is still the newest one.
    ///
    /// This is the only path that may clear the pending state. Applying an incoming
    /// document must never do so: the acknowledgement of our own push arrives back
    /// through the same listener that delivers genuine remote edits, and clearing the
    /// flag there reverted and then hid local edits made while the push was in flight.
    func markAsSynced(acknowledging pushedRevision: Int) {
        guard SyncConflictResolution.acknowledgedRevision(
            pushed: pushedRevision, pending: localRevision) == localRevision else {
            return
        }
        self.dirty = false
    }

    /// Sets expireAt to 30 days from now for Firestore TTL cleanup
    func setExpiration(from date: Date = Date()) {
        self.expireAt = Calendar.current.date(byAdding: .day, value: 30, to: date)
    }

    /// Clears expiration date when restoring
    func clearExpiration() {
        self.expireAt = nil
    }
}
