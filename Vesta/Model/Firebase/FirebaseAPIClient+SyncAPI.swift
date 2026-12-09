import Combine
import FirebaseFirestore
import Foundation
import os

// MARK: - SyncAPIClient Implementation
extension FirebaseAPIClient: SyncAPIClient {
    // MARK: - Public Methods

    /// Fetches updated entities from Firebase based on last sync time
    /// - Parameter userId: Current user's ID
    /// - Returns: Fetched entities keyed by entity type
    func fetchUpdatedEntities(userId: String) async throws -> [String: [[String: Any]]] {
        logger.info("Starting fetch of updated entities for user: \(userId)")

        let lastSyncTimestamp = self.getLastSyncTimestamp(for: userId)
        self.logger.debug("Using last sync time: \(lastSyncTimestamp.dateValue().description)")

        let pull = try await fetchEntitiesForUserAndFriends(
            userId: userId,
            lastSyncTimestamp: lastSyncTimestamp)

        self.updateLastSyncTime(for: userId, with: pull)
        return pull.changes
    }

    /// Synchronizes local entities to Firebase
    /// - Parameter dtos: Array of entity dictionaries to sync
    func syncEntities(dtos: [[String: Any]]) async throws {
        logger.info("Starting synchronization of \(dtos.count) entities to Firebase")

        let batches = self.prepareBatches(from: dtos)

        if batches.batches.isEmpty {
            self.logger.notice("No valid entities to synchronize")
            return
        }

        self.logger.info(
            "Prepared \(batches.batches.count) batches with total \(batches.validCount) operations (\(batches.skippedCount) entities skipped)"
        )

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.executeBatches(batches.batches, index: 0) { error in
                if let error = error {
                    self.logger.error(
                        "Batch execution failed: \(error.localizedDescription, privacy: .public)")
                    continuation.resume(throwing: error)
                } else {
                    self.logger.notice(
                        "Successfully synchronized \(batches.validCount) entities to Firebase")
                    continuation.resume()
                }
            }
        }
    }

    // MARK: - Private Methods - Entity Fetching

    private func getLastSyncTimestamp(for userId: String) -> Timestamp {
        let lastSyncKey = "lastSync_\(userId)"
        return UserDefaults.standard.timestampOrEpoch(forKey: lastSyncKey)
    }

    /// Reads our own user document, then every scope that hangs off it.
    ///
    /// The friend graph lives on our own user document, so it has to be read
    /// *before* the friend scopes can be enumerated. Awaiting it here is what
    /// guarantees shared entities are fetched at all on a cold start.
    private func fetchEntitiesForUserAndFriends(
        userId: String,
        lastSyncTimestamp: Timestamp
    ) async -> SyncPullResult {
        logger.info("Starting fetch of updated entities for user: \(userId)")

        let ownDocument = await readOwnUserDocument(userId: userId)

        var scopeResults: [SyncScopeResult] = []
        let friendIds = ownDocument.friendIds

        await withTaskGroup(of: SyncScopeResult.self) { group in
            for friendId in friendIds {
                group.addTask { [weak self] in
                    guard let self else {
                        return SyncScopeResult(
                            scope: .friendUserDocument(friendId: friendId),
                            changes: [:], highWaterMark: nil, failure: FirebaseError.unknown)
                    }
                    return await self.readFriendUserDocument(friendId: friendId)
                }
                group.addTask { [weak self] in
                    guard let self else {
                        return SyncScopeResult(
                            scope: .friendSharedEntities(friendId: friendId),
                            changes: [:], highWaterMark: nil, failure: FirebaseError.unknown)
                    }
                    return await self.readSharedEntitiesFromFriend(
                        friendId: friendId, lastSyncTimestamp: lastSyncTimestamp)
                }
            }

            group.addTask { [weak self] in
                guard let self else {
                    return SyncScopeResult(
                        scope: .ownEntities(userId: userId),
                        changes: [:], highWaterMark: nil, failure: FirebaseError.unknown)
                }
                return await self.readOwnEntities(
                    userId: userId, lastSyncTimestamp: lastSyncTimestamp)
            }

            for await result in group {
                scopeResults.append(result)
            }
        }

        scopeResults.append(ownDocument.scopeResult)

        let pull = SyncPullResult(scopeResults: scopeResults)
        if !pull.isComplete {
            let scopes = pull.failedScopes.map(\.debugDescription).joined(separator: ", ")
            self.logger.error(
                "Pull incomplete; scopes [\(scopes)] did not cover their window. The sync watermark will not advance, so the entities behind them are re-requested on the next pull.")
        }
        return pull
    }

    /// Our own user document, which carries the friend graph and is always applied
    /// regardless of the watermark.
    private func readOwnUserDocument(userId: String) async -> OwnUserDocument {
        let reference = db.collection("users").document(userId)
        self.logger.debug("Executing query: users/\(userId) document read")

        do {
            let snapshot = try await reference.getDocument()
            let data = desanitizeDTO(snapshot.data() ?? [:])
            let friendIds = (data["friendIds"] as? [String]) ?? []
            self.logger.debug("User has \(friendIds.count) friends")

            return OwnUserDocument(
                scopeResult: SyncScopeResult(
                    scope: .ownUserDocument(userId: userId),
                    changes: self.userChanges(from: snapshot),
                    highWaterMark: self.highWaterMark(of: snapshot)),
                friendIds: friendIds)
        } catch {
            self.logger.error(
                "Error fetching user document: \(error.localizedDescription, privacy: .public)")
            // A user document we cannot read means we do not know the friend graph,
            // so every friend scope is unknowable. Reporting this scope as failed pins
            // the watermark and retries the whole graph next pull, instead of silently
            // concluding that we have no friends.
            return OwnUserDocument(
                scopeResult: SyncScopeResult(
                    scope: .ownUserDocument(userId: userId),
                    changes: [:], highWaterMark: nil, failure: error),
                friendIds: [])
        }
    }

    /// Our own user document plus the friend graph needed to enumerate the other scopes.
    private struct OwnUserDocument {
        var scopeResult: SyncScopeResult
        var friendIds: [String]
    }

    /// Normalises a user document into the shape the processors expect.
    private func userChanges(from snapshot: DocumentSnapshot) -> [String: [[String: Any]]] {
        guard snapshot.exists else { return [:] }

        var data = desanitizeDTO(snapshot.data() ?? [:])
        data["uid"] = snapshot.documentID
        data["entityType"] = "User"
        data["ownerId"] = snapshot.documentID
        return ["User": [data]]
    }

    /// Splits a snapshot's document changes into updates and removals.
    ///
    /// Removals used to be skipped with a comment saying they were "handled elsewhere".
    /// They were not. Firestore reports `.removed` both when a document is deleted and when
    /// it stops matching a query, so a friend unsharing an entity — which flips `isShared`
    /// and therefore drops the document out of a `whereField("isShared", isEqualTo: true)`
    /// query — arrives here as a removal and was silently discarded. The local copy then
    /// stayed on the device forever with no error anywhere.
    ///
    /// The entity type of a removal is recovered from the entity types seen in earlier
    /// snapshots, because a removed document's payload is not part of the change.
    ///
    /// - Parameters:
    ///   - changes: the snapshot's document changes.
    ///   - scope: the scope the snapshot came from, recorded on removals for diagnostics.
    ///   - requireShared: filter updates to shared entities (the friend queries).
    /// - Returns: entity updates keyed by entity type, and the removals.
    private func partition(
        _ changes: [DocumentChange],
        listenerKey: String,
        scope: SyncScope? = nil,
        requireShared: Bool = false
    ) -> (updates: [String: [[String: Any]]], removals: [SyncRemoval]) {
        var rememberedTypes = knownEntityTypesByListener[listenerKey] ?? [:]
        var updates: [String: [[String: Any]]] = [:]
        var removals: [SyncRemoval] = []
        for change in changes {
            let documentID = change.document.documentID

            switch change.type {
            case .removed:
                // A removed document carries no payload, so the type has to come from what
                // was last seen.
                guard let entityType = rememberedTypes[documentID]
                    ?? (change.document.data()["entityType"] as? String)
                else {
                    logger.warning(
                        "Ignoring removal of document with unknown entityType: \\(documentID)")
                    continue
                }
                rememberedTypes.removeValue(forKey: documentID)
                removals.append(SyncRemoval(entityType: entityType, uid: documentID, scope: scope))

            case .added, .modified:
                var data = change.document.data()
                data["uid"] = documentID
                data = desanitizeDTO(data)

                if requireShared {
                    guard let isShared = data["isShared"] as? Bool, isShared else { continue }
                }

                guard let entityType = data["entityType"] as? String else {
                    logger.warning("Entity missing entityType field: \\(documentID)")
                    continue
                }

                rememberedTypes[documentID] = entityType
                updates[entityType, default: []].append(data)
            }
        }

        knownEntityTypesByListener[listenerKey] = rememberedTypes
        return (updates, removals)
    }

    /// The newest `lastModified` among `documents`, i.e. a scope's high-water mark.
    /// See `SyncPullResult` for why the cursor is built from these rather than from a
    /// single maximum across all scopes.
    private func highWaterMark(of documents: [QueryDocumentSnapshot]) -> Date? {
        newestLastModified(in: documents.map { $0.data() })
    }

    private func highWaterMark(of document: DocumentSnapshot) -> Date? {
        newestLastModified(in: [document.data() ?? [:]])
    }

    private func newestLastModified(in payloads: [[String: Any]]) -> Date? {
        payloads.compactMap { $0["lastModified"] as? Date }.max()
    }

    /// Groups query documents by their `entityType` discriminator.
    private func groupDocuments(_ documents: [QueryDocumentSnapshot]) -> [String: [[String: Any]]] {
        var grouped: [String: [[String: Any]]] = [:]

        for document in documents {
            var data = document.data()
            data["uid"] = document.documentID
            data = desanitizeDTO(data)

            guard let entityType = data["entityType"] as? String else {
                self.logger.warning("Entity missing entityType field: \(document.documentID)")
                continue
            }
            grouped[entityType, default: []].append(data)
        }

        return grouped
    }

    private func readOwnEntities(
        userId: String,
        lastSyncTimestamp: Timestamp
    ) async -> SyncScopeResult {
        let scope: SyncScope = .ownEntities(userId: userId)
        let entitiesCollection = db.collection("users").document(userId).collection("entities")

        self.logger.debug(
            "Executing query: users/\(userId)/entities where lastModified > \(lastSyncTimestamp.dateValue())"
        )

        do {
            let snapshot = try await entitiesCollection
                .whereField("lastModified", isGreaterThan: lastSyncTimestamp)
                .getDocuments(source: .default)
            self.logger.debug("Fetched \(snapshot.documents.count) entities for user \(userId)")
            return SyncScopeResult(
                scope: scope,
                changes: groupDocuments(snapshot.documents),
                highWaterMark: self.highWaterMark(of: snapshot.documents))
        } catch {
            self.logger.error(
                "Error fetching entities: \(error.localizedDescription, privacy: .public)")
            return SyncScopeResult(scope: scope, changes: [:], highWaterMark: nil, failure: error)
        }
    }

    /// Fetches a friend's user document, which is needed to resolve ownership.
    private func readFriendUserDocument(friendId: String) async -> SyncScopeResult {
        let scope: SyncScope = .friendUserDocument(friendId: friendId)
        let reference = db.collection("users").document(friendId)

        do {
            let snapshot = try await reference.getDocument()
            return SyncScopeResult(
                scope: scope,
                changes: userChanges(from: snapshot),
                highWaterMark: self.highWaterMark(of: snapshot))
        } catch {
            self.logger.error(
                "Error fetching friend user document \(friendId): \(error.localizedDescription, privacy: .public)")
            return SyncScopeResult(scope: scope, changes: [:], highWaterMark: nil, failure: error)
        }
    }

    private func readSharedEntitiesFromFriend(
        friendId: String,
        lastSyncTimestamp: Timestamp
    ) async -> SyncScopeResult {
        let scope: SyncScope = .friendSharedEntities(friendId: friendId)
        let friendEntitiesCollection = db.collection("users").document(friendId).collection(
            "entities")

        self.logger.debug(
            "Executing query: users/\(friendId)/entities where isShared = true AND lastModified > \(lastSyncTimestamp.dateValue())"
        )

        do {
            let snapshot = try await friendEntitiesCollection
                .whereField("isShared", isEqualTo: true)
                .whereField("lastModified", isGreaterThan: lastSyncTimestamp)
                .getDocuments(source: .default)
            self.logger.debug(
                "Fetched \(snapshot.documents.count) shared entities from friend \(friendId)")
            return SyncScopeResult(
                scope: scope,
                changes: groupDocuments(snapshot.documents),
                highWaterMark: self.highWaterMark(of: snapshot.documents))
        } catch {
            self.logger.error(
                "Error fetching shared entities from friend \(friendId): \(error.localizedDescription, privacy: .public)"
            )
            return SyncScopeResult(scope: scope, changes: [:], highWaterMark: nil, failure: error)
        }
    }

    /// Advances the watermark only when every scope covered its window.
    ///
    /// The cursor comes from the server read time of the reads that succeeded, not
    /// from the `lastModified` values in the payload. Advancing to the newest
    /// payload timestamp skips entities: our own user document is always included in
    /// the results regardless of the watermark, and an invite handshake bumps its
    /// `lastModified`, which would drag the watermark past entities that had not
    /// arrived yet.
    private func updateLastSyncTime(for userId: String, with pull: SyncPullResult) {
        let lastSyncKey = "lastSync_\(userId)"
        let current = UserDefaults.standard.timestampOrEpoch(forKey: lastSyncKey)

        guard let safeCursor = pull.safeCursor(after: current.dateValue()),
            safeCursor > current.dateValue()
        else {
            logger.debug(
                "Not advancing the sync watermark: either the pull did not cover every scope, or no scope observed anything newer than the current watermark")
            return
        }

        UserDefaults.standard.setTimestamp(Timestamp(date: safeCursor), forKey: lastSyncKey)
        logger.debug(
            "Advanced the sync watermark to the earliest high-water mark across the \(pull.scopeResults.count) scopes of this pull")
    }

    /// Advances the user's sync watermark when a real-time listener delivers documents
    /// with a newer `lastModified` timestamp, so the next app launch doesn't re-pull
    /// documents already received during the active session.
    private func advanceWatermarkFromRealtimeUpdates(
        for userId: String,
        entityUpdates: [String: [[String: Any]]]
    ) {
        let allPayloads = entityUpdates.values.flatMap { $0 }
        guard let newest = newestLastModified(in: allPayloads) else { return }

        let lastSyncKey = "lastSync_\(userId)"
        let current = UserDefaults.standard.timestampOrEpoch(forKey: lastSyncKey).dateValue()
        if newest > current {
            UserDefaults.standard.setTimestamp(Timestamp(date: newest), forKey: lastSyncKey)
        }
    }

    // MARK: - Private Methods - Entity Syncing

    private struct BatchResult {
        let batches: [WriteBatch]
        let validCount: Int
        let skippedCount: Int
    }

    private func prepareBatches(from dtos: [[String: Any]]) -> BatchResult {
        let batchSize = 450  // Slightly less than Firestore's limit of 500
        var batches: [WriteBatch] = []
        var currentBatch = self.db.batch()
        var operationCount = 0
        var validOperations = 0
        var skippedOperations = 0

        for (index, dto) in dtos.enumerated() {
            guard let entityType = dto["entityType"] as? String,
                let uid = dto["uid"] as? String,
                let ownerId = dto["ownerId"] as? String
            else {
                skippedOperations += 1
                logger.warning(
                    "Skipping entity at index \(index): missing required fields (entityType, uid, or ownerId), dto: \(dto, privacy: .private)"
                )
                continue
            }

            // Non-user entities are stored under users/{ownerId}/entities — an
            // empty ownerId would form an invalid document path.
            guard entityType == "User" || !ownerId.isEmpty else {
                skippedOperations += 1
                logger.warning(
                    "Skipping \(entityType) at index \(index): empty ownerId, uid=\(uid, privacy: .private)"
                )
                continue
            }

            var sanitizedDTO = sanitizeDTO(dto)
            sanitizedDTO["lastModified"] = FieldValue.serverTimestamp()

            // Create document reference based on entity type
            let docRef: DocumentReference

            if entityType == "User" {
                // User entities are stored directly in /users/{userId}
                docRef = db.collection("users").document(uid)

                // Remove entityType field for User documents to keep them clean
                sanitizedDTO.removeValue(forKey: "entityType")

                // friendIds and the invite arrays are mutated exclusively by the
                // invite operations (arrayUnion/arrayRemove). Never overwrite them
                // in a wholesale sync push — that would clobber concurrent remote
                // changes (e.g. an invite arriving between pull and push).
                sanitizedDTO.removeValue(forKey: "friendIds")
                sanitizedDTO.removeValue(forKey: "sentInvites")
                sanitizedDTO.removeValue(forKey: "receivedInvites")

                // Publish the public directory entry used for user search.
                // Full overwrite (no merge) so removed profile fields disappear.
                let directoryRef = db.collection("userDirectory").document(uid)
                currentBatch.setData(
                    directoryDTO(from: sanitizedDTO, uid: uid), forDocument: directoryRef)
            } else {
                // All other entities go in the entities subcollection
                docRef = db.collection("users").document(ownerId).collection("entities").document(
                    uid)
            }

            // Add to batch
            currentBatch.setData(sanitizedDTO, forDocument: docRef, merge: true)

            validOperations += 1
            // User pushes write an extra document (the public directory entry)
            operationCount += (entityType == "User" ? 2 : 1)

            logger.debug(
                "Added entity to batch: type=\(entityType), uid=\(uid), ownerId=\(ownerId), batchCount=\(operationCount)"
            )

            // If we've reached batch limit, start a new batch
            if operationCount >= batchSize {
                batches.append(currentBatch)
                logger.info("Batch complete with \(operationCount) operations, creating new batch")
                currentBatch = db.batch()
                operationCount = 0
            }
        }

        // Add final batch if it has operations
        if operationCount > 0 {
            batches.append(currentBatch)
            logger.info("Added final batch with \(operationCount) operations")
        }

        return BatchResult(
            batches: batches,
            validCount: validOperations,
            skippedCount: skippedOperations
        )
    }

    /// Builds the public directory DTO from a sanitized User DTO.
    /// Only non-sensitive, searchable fields; nil/NSNull values are omitted.
    private func directoryDTO(from userDTO: [String: Any], uid: String) -> [String: Any] {
        var dto: [String: Any] = ["uid": uid]
        if let discoverable = userDTO["discoverable"] as? Bool {
            dto["discoverable"] = discoverable
        } else {
            dto["discoverable"] = false
        }
        if let email = userDTO["email"] as? String {
            dto["email"] = email
            dto["emailLowercase"] = email.lowercased()
        }
        if let displayName = userDTO["displayName"] as? String {
            dto["displayName"] = displayName
            dto["displayNameLowercase"] = displayName.lowercased()
        }
        if let photoURL = userDTO["photoURL"] as? String {
            dto["photoURL"] = photoURL
        }
        return dto
    }

    private func executeBatches(
        _ batches: [WriteBatch],
        index: Int,
        completion: @escaping (Error?) -> Void
    ) {
        guard index < batches.count else {
            logger.debug("All batches executed successfully")
            completion(nil)
            return
        }

        let batchNumber = index + 1
        logger.info("Executing batch \(batchNumber)/\(batches.count)")

        let signpostID = OSSignpostID(log: .default)
        os_signpost(
            .begin, log: .default, name: "BatchCommit", signpostID: signpostID, "Batch %d",
            batchNumber
        )

        batches[index].commit { [weak self] error in
            guard let self = self else {
                completion(FirebaseError.unknown)
                return
            }

            os_signpost(
                .end, log: .default, name: "BatchCommit", signpostID: signpostID, "Batch %d",
                batchNumber
            )

            if let error = error {
                self.logger.error(
                    "Batch \(batchNumber) failed: \(error.localizedDescription, privacy: .public)"
                )
                completion(error)
                return
            }

            self.logger.info("Batch \(batchNumber) committed successfully")

            // Continue with the next batch
            self.executeBatches(batches, index: index + 1, completion: completion)
        }
    }

    // MARK: - Real-time Subscription

    /// Subscribes to real-time updates for a user's entities and shared entities from friends
    /// - Parameters:
    ///   - userId: The ID of the user whose entities to subscribe to
    ///   - onUpdate: Callback function triggered when entities are updated
    /// - Returns: A cancellable object that, when cancelled, will unsubscribe from updates
    func subscribeToEntityUpdates(
        for userId: String,
        onUpdate: @escaping (_ entityData: [String: [[String: Any]]]) -> Void,
        onRemoval: @escaping (_ removals: [SyncRemoval]) -> Void
    ) -> AnyCancellable {
        logger.info("Setting up real-time subscription for user: \(userId)")

        // Subscribe to user document changes
        let userDocRef = db.collection("users").document(userId)
        let userListenerKey = "user_\(userId)"

        // Remove any existing user document listener
        listeners[userListenerKey]?.remove()

        // Set up a new listener for the user document
        let userListener = userDocRef.addSnapshotListener { [weak self] (document, error) in
            guard let self = self else { return }

            if let error = error {
                self.logger.error(
                    "Error listening for user updates: \(error.localizedDescription, privacy: .public)"
                )
                return
            }

            guard let document = document, document.exists else { return }

            var userData = document.data() ?? [:]

            // Convert Firestore types to Swift native types
            userData = self.desanitizeDTO(userData)

            // Always ensure friend listeners are set up (even if the initial user document
            // snapshot comes from cache right after `readOwnUserDocument` in `pullChanges()`).
            if let friendIds = userData["friendIds"] as? [String] {
                self.updateFriendSubscriptions(
                    userId: userId, friendIds: friendIds, onUpdate: onUpdate, onRemoval: onRemoval)
            }

            // Only emit a data update if this is a server snapshot without pending writes
            if document.metadata.hasPendingWrites || document.metadata.isFromCache {
                return
            }

            // Add required fields for consistency
            userData["uid"] = document.documentID
            userData["entityType"] = "User"
            userData["ownerId"] = document.documentID

            // Create the update payload
            let entityUpdates: [String: [[String: Any]]] = ["User": [userData]]

            self.logger.debug("Emitting real-time update for user document: \(document.documentID)")

            // Use the main thread for the callback to ensure UI updates work correctly
            DispatchQueue.main.async {
                onUpdate(entityUpdates)
            }
        }

        // Store the user document listener
        listeners[userListenerKey] = userListener

        // Now subscribe to entities collection changes
        let entitiesCollection = db.collection("users").document(userId).collection("entities")
        let entitiesListenerKey = "entities_\(userId)"

        // Remove any existing entities listener
        listeners[entitiesListenerKey]?.remove()

        // Filter real-time listener by the current sync watermark so attaching the
        // listener on app launch reads 0 unchanged documents instead of scanning all
        // 200-300 entities in the collection.
        let listenerStartTimestamp = getLastSyncTimestamp(for: userId)
        let entitiesListener =
            entitiesCollection
            .whereField("lastModified", isGreaterThan: listenerStartTimestamp)
            .addSnapshotListener { [weak self] (snapshot, error) in
                guard let self = self else { return }

                if let error = error {
                    self.logger.error(
                        "Error listening for entity updates: \(error.localizedDescription, privacy: .public)"
                    )
                    return
                }

                guard let snapshot = snapshot else { return }

                // Skip updates that are just metadata changes or local writes
                if snapshot.metadata.hasPendingWrites || snapshot.metadata.isFromCache {
                    return
                }

                let (entityUpdates, removals) = self.partition(
                    snapshot.documentChanges, listenerKey: entitiesListenerKey,
                    scope: .ownEntities(userId: userId))

                if !entityUpdates.isEmpty {
                    self.logger.debug(
                        "Emitting real-time update with \(entityUpdates.values.map { $0.count }.reduce(0, +)) entities"
                    )
                    self.advanceWatermarkFromRealtimeUpdates(
                        for: userId, entityUpdates: entityUpdates)
                    DispatchQueue.main.async { onUpdate(entityUpdates) }
                }

                if !removals.isEmpty {
                    self.logger.debug("Emitting \(removals.count) removals from our own entities")
                    DispatchQueue.main.async { onRemoval(removals) }
                }
            }

        // Store the entities listener
        listeners[entitiesListenerKey] = entitiesListener

        // Note: Friend subscriptions are configured automatically by `userListener`
        // above (via `updateFriendSubscriptions`), avoiding a redundant `userDocRef.getDocument`
        // read and double-registration of friend snapshot listeners.

        // Return a cancellable that removes all listeners when cancelled
        return AnyCancellable { [weak self] in
            guard let self = self else { return }

            self.logger.info("Cancelling real-time subscriptions for user: \(userId)")

            // Remove user and entities listeners
            self.listeners[userListenerKey]?.remove()
            self.listeners[entitiesListenerKey]?.remove()
            self.listeners.removeValue(forKey: userListenerKey)
            self.listeners.removeValue(forKey: entitiesListenerKey)

            // Remove all friend listeners
            for (key, listener) in self.listeners {
                if key.starts(with: "friend_entities_\(userId)_")
                    || key.starts(with: "friend_document_\(userId)_")
                {
                    listener.remove()
                    self.listeners.removeValue(forKey: key)
                }
            }
        }
    }

    /// Sets up listeners for friend user documents
    private func setupFriendUserDocumentListeners(
        userId: String,
        friendIds: [String],
        onUpdate: @escaping (_ entityData: [String: [[String: Any]]]) -> Void,
        onRemoval: @escaping (_ removals: [SyncRemoval]) -> Void
    ) {
        for friendId in friendIds {
            setupFriendUserDocumentListener(userId: userId, friendId: friendId, onUpdate: onUpdate, onRemoval: onRemoval)
        }
    }

    /// Sets up a listener for a specific friend's user document
    private func setupFriendUserDocumentListener(
        userId: String,
        friendId: String,
        onUpdate: @escaping (_ entityData: [String: [[String: Any]]]) -> Void,
        onRemoval: @escaping (_ removals: [SyncRemoval]) -> Void
    ) {
        let listenerKey = "friend_document_\(userId)_\(friendId)"

        // Remove any existing listener for this friend's document
        listeners[listenerKey]?.remove()

        // Get reference to friend's user document
        let friendDocRef = db.collection("users").document(friendId)

        // Set up a new real-time listener for the friend's user document
        let listener = friendDocRef.addSnapshotListener { [weak self] (document, error) in
            guard let self = self else { return }

            if let error = error {
                self.logger.error(
                    "Error listening for friend user document \(friendId): \(error.localizedDescription, privacy: .public)"
                )
                return
            }

            guard let document = document, document.exists else { return }

            // Skip updates that are just metadata changes or local writes
            if document.metadata.hasPendingWrites || document.metadata.isFromCache {
                return
            }

            var userData = document.data() ?? [:]

            // Convert Firestore types to Swift native types
            userData = self.desanitizeDTO(userData)

            // Add required fields for consistency
            userData["uid"] = document.documentID
            userData["entityType"] = "User"
            userData["ownerId"] = document.documentID

            // Create the update payload
            let entityUpdates: [String: [[String: Any]]] = ["User": [userData]]

            self.logger.debug(
                "Emitting real-time update for friend user document: \(document.documentID)")

            // Use the main thread for the callback to ensure UI updates work correctly
            DispatchQueue.main.async {
                onUpdate(entityUpdates)
            }
        }

        // Store the friend document listener
        listeners[listenerKey] = listener
    }

    /// Sets up listeners for shared entities from a user's friends
    private func setupFriendEntityListeners(
        userId: String,
        friendIds: [String],
        onUpdate: @escaping (_ entityData: [String: [[String: Any]]]) -> Void,
        onRemoval: @escaping (_ removals: [SyncRemoval]) -> Void
    ) {
        for friendId in friendIds {
            setupFriendEntityListener(
                userId: userId, friendId: friendId,
                onUpdate: onUpdate, onRemoval: onRemoval)
        }
    }

    /// Sets up a listener for shared entities from a specific friend
    private func setupFriendEntityListener(
        userId: String,
        friendId: String,
        onUpdate: @escaping (_ entityData: [String: [[String: Any]]]) -> Void,
        onRemoval: @escaping (_ removals: [SyncRemoval]) -> Void
    ) {
        let listenerKey = "friend_entities_\(userId)_\(friendId)"

        // Remove any existing listener for this friend
        listeners[listenerKey]?.remove()

        // Get reference to friend's entities collection
        let friendEntitiesCollection = db.collection("users").document(friendId).collection(
            "entities")

        // Filter by `lastModified > listenerStartTimestamp` so attaching a friend listener
        // on app launch reads 0 unchanged documents instead of re-reading all shared entities.
        let listenerStartTimestamp = getLastSyncTimestamp(for: userId)
        let listener =
            friendEntitiesCollection
            .whereField("isShared", isEqualTo: true)
            .whereField("lastModified", isGreaterThan: listenerStartTimestamp)
            .addSnapshotListener { [weak self] (snapshot, error) in
                guard let self = self else { return }

                // Log every time this subscription triggers a read
                self.logger.info(
                    "Entity subscription read for friend \(friendId) (user: \(userId)) triggered"
                )

                if let error = error {
                    self.logger.error(
                        "Error listening for friend \(friendId) shared entities: \(error.localizedDescription, privacy: .public)"
                    )
                    return
                }

                guard let snapshot = snapshot else { return }

                // Skip updates that are just metadata changes or local writes
                if snapshot.metadata.hasPendingWrites || snapshot.metadata.isFromCache {
                    return
                }

                let (entityUpdates, removals) = self.partition(
                    snapshot.documentChanges,
                    listenerKey: listenerKey,
                    scope: .friendSharedEntities(friendId: friendId),
                    requireShared: true)

                if !entityUpdates.isEmpty {
                    self.logger.debug(
                        "Emitting real-time update with \(entityUpdates.values.map { $0.count }.reduce(0, +)) shared entities from friend \(friendId)"
                    )
                    self.advanceWatermarkFromRealtimeUpdates(
                        for: userId, entityUpdates: entityUpdates)
                    DispatchQueue.main.async { onUpdate(entityUpdates) }
                }

                if !removals.isEmpty {
                    self.logger.debug("Emitting \(removals.count) removals for friend \(friendId)")
                    DispatchQueue.main.async { onRemoval(removals) }
                }
            }

        // Store the friend entities listener
        listeners[listenerKey] = listener
    }

    /// Updates subscriptions when the friends list changes
    private func updateFriendSubscriptions(
        userId: String,
        friendIds: [String],
        onUpdate: @escaping (_ entityData: [String: [[String: Any]]]) -> Void,
        onRemoval: @escaping (_ removals: [SyncRemoval]) -> Void
    ) {
        // Get current friend entity and document listeners
        var currentFriendEntityIds = Set<String>()
        var currentFriendDocumentIds = Set<String>()

        // Extract friend IDs from entity listeners
        for key in listeners.keys {
            if key.starts(with: "friend_entities_\(userId)_") {
                let friendId = String(key.dropFirst("friend_entities_\(userId)_".count))
                currentFriendEntityIds.insert(friendId)
            }
        }

        // Extract friend IDs from document listeners
        for key in listeners.keys {
            if key.starts(with: "friend_document_\(userId)_") {
                let friendId = String(key.dropFirst("friend_document_\(userId)_".count))
                currentFriendDocumentIds.insert(friendId)
            }
        }

        let newFriendIds = Set(friendIds)

        // Remove entity listeners for friends that are no longer in the list
        for friendId in currentFriendEntityIds {
            if !newFriendIds.contains(friendId) {
                let key = "friend_entities_\(userId)_\(friendId)"
                listeners[key]?.remove()
                listeners.removeValue(forKey: key)
                logger.debug("Removed entity listener for former friend: \(friendId)")
            }
        }

        // Remove document listeners for friends that are no longer in the list
        for friendId in currentFriendDocumentIds {
            if !newFriendIds.contains(friendId) {
                let key = "friend_document_\(userId)_\(friendId)"
                listeners[key]?.remove()
                listeners.removeValue(forKey: key)
                logger.debug("Removed document listener for former friend: \(friendId)")
            }
        }

        // Add listeners for new friends
        for friendId in newFriendIds {
            // Add entity listener if needed
            if !currentFriendEntityIds.contains(friendId) {
                logger.info(
                    "Adding entity subscription for friend \(friendId) (user: \(userId))"
                )
                setupFriendEntityListener(
                    userId: userId, friendId: friendId,
                    onUpdate: onUpdate, onRemoval: onRemoval)
                logger.debug("Added entity listener for new friend: \(friendId)")
            }

            // Add document listener if needed
            if !currentFriendDocumentIds.contains(friendId) {
                setupFriendUserDocumentListener(
                    userId: userId, friendId: friendId, onUpdate: onUpdate, onRemoval: onRemoval)
                logger.debug("Added document listener for new friend: \(friendId)")
            }
        }
    }
}
