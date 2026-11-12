import Foundation
import SwiftData

/// Decides whether a document that arrived from the backend may overwrite a local
/// entity, and whether the local pending-revision bookkeeping may be cleared.
///
/// This exists because bug 1 was caused by the apply path doing push-path work. Every
/// entity processor ended with an unconditional `markAsSynced()`. The acknowledgement of
/// one of *our own* pushes arrives back through the snapshot listener, so the processor
/// applied the echoed payload over the live entity and then cleared its dirty flag. A
/// local edit made while the push was in flight was reverted *and* marked clean, so it
/// was never re-pushed.
///
/// The rule, stated once:
///
/// - An older revision is ignored outright.
/// - An equal revision is a no-op: our own write coming back, or a re-delivery.
/// - A strictly newer revision is applied.
///
/// In no case does applying a document clear the pending revision. Only a push receipt
/// may do that, because only a push knows which revision it actually carried.
enum SyncConflictResolution {

    enum Decision: Equatable {
        /// Ignore the document; local state wins.
        case ignore
        /// Apply it, and acknowledge the revision it carried.
        case apply(revision: Int)
        /// Apply it, but leave the pending revision alone: this device still has a newer
        /// edit that has not been pushed yet.
        case applyKeepingPending(revision: Int)
    }

    /// - Parameters:
    ///   - incomingRevision: the revision carried by the incoming document.
    ///   - localRevision: the newest revision written on this device.
    static func decide(incomingRevision: Int, localRevision: Int) -> Decision {
        if incomingRevision < localRevision { return .ignore }
        if incomingRevision == localRevision { return .applyKeepingPending(revision: incomingRevision) }
        return .apply(revision: incomingRevision)
    }

    /// The revision a successful push may clear.
    ///
    /// Only the revision that was actually sent may be acknowledged. A local edit made
    /// while the push was in flight has a higher revision and stays pending.
    static func acknowledgedRevision(pushed revision: Int, pending localRevision: Int) -> Int {
        min(revision, localRevision)
    }

    /// Reads the revision of an incoming document, if it carries one.
    ///
    /// Documents written by older clients have no `localRevision`, so a missing value
    /// falls back to `fallback` — callers treat that as "cannot compare", which the
    /// processors handle as "apply the scalars but leave the pending state alone".
    static func revision(of data: [String: Any], fallback: Int? = nil) -> Int? {
        (data["localRevision"] as? Int) ?? fallback
    }
}

extension SyncableEntity {
    /// Applies an incoming document only when it is strictly newer than the local
    /// revision, and never clears the pending state as a side effect.
    ///
    /// A *newly created* local row is the exception: it was built from a remote document
    /// rather than from a local edit, so there is nothing pending to preserve and it must
    /// not be scheduled for push. Processors therefore set `dirty = false` at creation
    /// time and leave this method in charge of everything else.
    ///
    /// - Returns: what was done, for logging and tests.
    @discardableResult
    func applyIfNewer(_ data: [String: Any]) -> SyncConflictResolution.Decision {
        guard let incoming = SyncConflictResolution.revision(of: data) else {
            // No revision to compare against (legacy document). Apply the scalars —
            // that is what the sync has always done — but leave the pending state
            // untouched so an unacked local edit is still re-pushed.
            update(from: data)
            return .applyKeepingPending(revision: localRevision)
        }

        let decision = SyncConflictResolution.decide(
            incomingRevision: incoming, localRevision: localRevision)

        switch decision {
        case .ignore:
            return decision
        case .apply, .applyKeepingPending:
            update(from: data)
            localRevision = max(localRevision, incoming)
            return decision
        }
    }

    /// Marks an entity that was just created from a remote document.
    ///
    /// New rows default to `dirty = true` because a locally created entity does need
    /// pushing. One built while ingesting a remote document does not, and pushing it
    /// back would be a pointless round trip.
    func markAsCreatedFromRemote(revision: Int?) {
        self.localRevision = revision ?? 0
        self.dirty = false
        self.lastDirtiedAt = nil
    }
}