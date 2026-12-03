import Foundation
import SwiftData
import UserNotifications

/// Deletes the local SwiftData store and resets sync state so that the next sync
/// performs a full fetch from the server. Used by the recovery flow when the
/// local database cannot be opened (e.g. corruption or a failed migration), and
/// by sign-out / account-deletion flows to scrub local data between accounts.
enum LocalDataReset {
    /// Prefix of the UserDefaults keys holding per-user sync timestamps
    /// (see `getLastSyncTimestamp(for:)` in FirebaseAPIClient+SyncAPI).
    static let lastSyncKeyPrefix = "lastSync_"

    /// Scrubs per-user sync timestamps so the next pull fetches everything
    /// from epoch (a full re-download from Firestore).
    static func resetSyncTimestamps(defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(lastSyncKeyPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    /// Wipes every locally stored piece of user data in-place while the app keeps
    /// running on the same `ModelContainer` (used on sign-out and account deletion).
    @MainActor
    static func wipeInMemoryStore(
        modelContext: ModelContext,
        defaults: UserDefaults = .standard,
        notificationCenter: UNUserNotificationCenter = .current(),
        clearAPIKey: Bool = false
    ) throws {
        try deleteAll(TodoItem.self, in: modelContext)
        try deleteAll(Meal.self, in: modelContext)
        try deleteAll(Recipe.self, in: modelContext)
        try deleteAll(ShoppingListItem.self, in: modelContext)
        try deleteAll(TodoItemCategory.self, in: modelContext)
        try deleteAll(Invite.self, in: modelContext)
        try deleteAll(User.self, in: modelContext)
        try modelContext.save()

        if clearAPIKey {
            APIKeyManager.deleteAPIKey()
        }
        notificationCenter.removeAllPendingNotificationRequests()
        resetSyncTimestamps(defaults: defaults)
    }

    private static func deleteAll<T: PersistentModel>(
        _ type: T.Type, in modelContext: ModelContext
    ) throws {
        for object in try modelContext.fetch(FetchDescriptor<T>()) {
            modelContext.delete(object)
        }
    }

    /// Deletes the local store files on disk and resets local sync state.
    ///
    /// - Parameters:
    ///   - storeURL: location of the SwiftData store (defaults to the default store)
    ///   - defaults: defaults to scrub sync timestamps from (injectable for tests)
    ///   - fileManager: file manager to use (injectable for tests)
    static func resetLocalStore(
        storeURL: URL = ModelContainerHelper.defaultStoreURL,
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) throws {
        // 1. Delete the SQLite store and its sidecar files; missing files are fine.
        for suffix in ["", "-wal", "-shm"] {
            let fileURL = storeURL.deletingLastPathComponent()
                .appending(path: storeURL.lastPathComponent + suffix)
            if fileManager.fileExists(atPath: fileURL.path(percentEncoded: false)) {
                try fileManager.removeItem(at: fileURL)
            }
        }

        // 2. Clear per-user sync timestamps so the next pull fetches everything
        //    from epoch (a full re-download from Firestore).
        resetSyncTimestamps(defaults: defaults)

        // 3. Cancel pending local notifications; they reference wiped TodoItems.
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}
