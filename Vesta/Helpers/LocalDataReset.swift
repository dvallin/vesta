import Foundation
import UserNotifications

/// Deletes the local SwiftData store and resets sync state so that the next sync
/// performs a full fetch from the server. Used by the recovery flow when the
/// local database cannot be opened (e.g. corruption or a failed migration).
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

    /// Deletes the local store and resets local sync state.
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
