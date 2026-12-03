import Foundation

/// One independently-readable slice of the backend for a single user.
///
/// A pull reads several of these concurrently. Each is a separate Firestore
/// query, which means each can fail on its own, and the watermark is shared
/// across all of them — so the scope is the unit that decides whether a pull
/// may advance that watermark.
enum SyncScope: Hashable {
    /// `users/{userId}` — the signed-in user's own profile.
    case ownUserDocument(userId: String)
    /// `users/{userId}/entities`
    case ownEntities(userId: String)
    /// `users/{friendId}` — a friend's profile, needed to resolve ownership.
    case friendUserDocument(friendId: String)
    /// `users/{friendId}/entities` where `isShared == true`
    case friendSharedEntities(friendId: String)

    var debugDescription: String {
        switch self {
        case .ownUserDocument(let userId): return "ownUserDocument(\(userId))"
        case .ownEntities(let userId): return "ownEntities(\(userId))"
        case .friendUserDocument(let friendId): return "friendUserDocument(\(friendId))"
        case .friendSharedEntities(let friendId): return "friendSharedEntities(\(friendId))"
        }
    }
}

/// What a single scope contributed to a pull.
struct SyncScopeResult {
    var scope: SyncScope
    /// Documents keyed by entity type, e.g. `["Recipe": [[String: Any]]]`.
    var changes: [String: [[String: Any]]]
    /// Newest `lastModified` this scope actually observed, i.e. its high-water mark.
    var highWaterMark: Date?
    /// Non-nil when the scope could not be read.
    var failure: Error?

    init(
        scope: SyncScope,
        changes: [String: [[String: Any]]],
        highWaterMark: Date? = nil,
        failure: Error? = nil
    ) {
        self.scope = scope
        self.changes = changes
        self.highWaterMark = highWaterMark
        self.failure = failure
    }
}

/// The combined outcome of reading every scope for one user.
///
/// The type exists to make "succeeded, but with a hole in it" unable to advance
/// the watermark: `safeCursor(after:)` returns nil unless every scope succeeded.
///
/// Note on the cursor source: `QuerySnapshot`/`DocumentSnapshot` do not expose a
/// server read time in firebase-ios-sdk 11.10.0, so a read-time-derived cursor is
/// not available. The next best sound basis is the *minimum* across scopes of each
/// scope's own high-water mark. The old code instead took the *maximum* across all
/// scopes, which is unsound: our own user document is always included in the results
/// regardless of the watermark, and an invite handshake bumps its `lastModified`, so
/// one watermark-ignoring document could drag the cursor past entities that had not
/// arrived yet.
struct SyncPullResult {
    var scopeResults: [SyncScopeResult]

    init(scopeResults: [SyncScopeResult]) {
        self.scopeResults = scopeResults
    }

    /// Scopes that could not be read.
    var failedScopes: [SyncScope] {
        scopeResults.filter { $0.failure != nil }.map(\.scope)
    }

    var isComplete: Bool {
        failedScopes.isEmpty
    }

    /// All successfully-read documents, merged by entity type.
    var changes: [String: [[String: Any]]] {
        scopeResults.reduce(into: [String: [[String: Any]]]()) { merged, result in
            for (entityType, documents) in result.changes {
                merged[entityType, default: []].append(contentsOf: documents)
            }
        }
    }

    /// The cursor that may safely be persisted, or nil if the watermark must stay put.
    ///
    /// - Parameter current: the cursor currently in use; the result never moves backwards.
    func safeCursor(after current: Date) -> Date? {
        guard isComplete else { return nil }

        // A scope that returned nothing imposes no constraint: its query already
        // proved there is nothing above the window we had covered. Only scopes that
        // actually observed documents can bound how far the cursor may move.
        let bounds = scopeResults.compactMap(\.highWaterMark)
        guard let earliest = bounds.min() else { return current }

        return max(current, earliest)
    }
}