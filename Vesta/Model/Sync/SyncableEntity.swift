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

    func markAsDirty()
    func softDelete(currentUser: User)
    func restore(currentUser: User)

    func toDTO() -> [String: Any]
}

extension SyncableEntity {
    func markAsDirty() {
        self.dirty = true
    }
    func markAsSynced() {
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
