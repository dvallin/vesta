import Foundation
import OSLog
import SwiftData

class UserEntityProcessor: BaseEntityProcessor, EntityProcessor {
    var users: UserService

    init(modelContext: ModelContext, logger: Logger, users: UserService) {
        self.users = users
        super.init(modelContext: modelContext, logger: logger)
    }

    @MainActor
    func process(entities: [[String: Any]]) async throws {
        self.logger.info("Processing \(entities.count) User entities")

        for data in entities {
            guard let uid = data["uid"] as? String else {
                self.logger.warning("Skipping User entity without UID")
                continue
            }

            // Check if entity exists or create a new one
            let user: User
            if let existingUser = try users.fetchUnique(withUID: uid) {
                user = existingUser
                self.logger.debug("Found existing User with UID: \(uid)")
            } else {
                // For new users, we need just the UID - the rest will be updated
                user = User(uid: uid)
                modelContext.insert(user)
                // Built from a remote document, not from a local edit: nothing to push back.
                user.markAsCreatedFromRemote(revision: SyncConflictResolution.revision(of: data))
                self.logger.debug("Created new User with UID: \(uid)")
            }

            // Update properties
            let decision = user.applyIfNewer(data)
            if decision == .ignore {
                self.logger.debug("Ignoring stale User document: \(uid)")
                continue
            }

            // Owner — self-ownership (ownerId == uid) resolves naturally because
            // the user was inserted above and is fetchable by its own UID.
            reconcileRef(\.owner, of: user, from: data, key: "ownerId", fetch: users.fetchUnique)

            reconcileMany(\.friends, of: user, from: data, key: "friendIds", fetchMany: users.fetchMany)

            // The pending state is deliberately NOT cleared here. Only the push that
            // carried a revision may acknowledge it — see `SyncConflictResolution`.
            self.logger.debug("Successfully processed User: \(uid)")
        }
    }
}
