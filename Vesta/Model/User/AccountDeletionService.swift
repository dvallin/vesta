import FirebaseAuth
import Foundation
import SwiftData
import UserNotifications
import os

/// Seam around the Firebase Auth operations required for account deletion,
/// so the flow stays unit-testable without a live Firebase backend.
protocol AccountAuthProviding {
    /// UID of the currently signed-in account, nil when signed out.
    var currentUID: String? { get }

    /// Re-authenticates with the account's password. Firebase requires a recent
    /// login before `delete()`; this refreshes the credential.
    func reauthenticate(password: String) async throws

    /// Permanently deletes the Firebase Auth account (signs out implicitly).
    func deleteCurrentUser() async throws
}

/// Live implementation backed by FirebaseAuth.
final class FirebaseAccountAuthProvider: AccountAuthProviding {
    var currentUID: String? { Auth.auth().currentUser?.uid }

    func reauthenticate(password: String) async throws {
        guard let user = Auth.auth().currentUser, let email = user.email else {
            throw AccountDeletionError.notSignedIn
        }
        let credential = EmailAuthProvider.credential(withEmail: email, password: password)
        try await user.reauthenticate(with: credential)
    }

    func deleteCurrentUser() async throws {
        guard let user = Auth.auth().currentUser else {
            throw AccountDeletionError.notSignedIn
        }
        try await user.delete()
    }
}

enum AccountDeletionError: Error, LocalizedError {
    case notSignedIn

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return NSLocalizedString(
                "No account is currently signed in.", comment: "Account deletion error")
        }
    }
}

/// Permanently deletes the user's account and all associated data, as required
/// by App Store Review Guideline 5.1.1(v) for apps with account creation.
///
/// Order of operations:
/// 1. Reauthenticate (fresh credential; Firestore deletes and `delete()` need it)
/// 2. Remote wipe (Firestore: entities, userDirectory, user document)
/// 3. Local wipe (SwiftData, Keychain, notifications, sync timestamps)
/// 4. Delete the Firebase Auth account — signs out implicitly, which flips the
///    app back to the login screen via the auth-state listener.
///
/// Steps 2–3 are idempotent, so a failed attempt can simply be retried.
final class AccountDeletionService {
    private let modelContext: ModelContext
    private let apiClient: AccountDeletionAPIClient
    private let authProvider: AccountAuthProviding
    private let defaults: UserDefaults
    private let notificationCenter: UNUserNotificationCenter
    private let logger = Logger(subsystem: "com.app.Vesta", category: "AccountDeletion")

    init(
        modelContext: ModelContext,
        apiClient: AccountDeletionAPIClient = FirebaseAPIClient(),
        authProvider: AccountAuthProviding = FirebaseAccountAuthProvider(),
        defaults: UserDefaults = .standard,
        notificationCenter: UNUserNotificationCenter = .current()
    ) {
        self.modelContext = modelContext
        self.apiClient = apiClient
        self.authProvider = authProvider
        self.defaults = defaults
        self.notificationCenter = notificationCenter
    }

    @MainActor
    func deleteAccount(password: String) async throws {
        guard let uid = authProvider.currentUID else {
            throw AccountDeletionError.notSignedIn
        }

        // 1. Fresh credential (also validates the password before anything is deleted)
        try await authProvider.reauthenticate(password: password)

        // 2. Remote wipe — aborts here leave the account fully intact
        logger.info("Deleting remote data for account")
        try await apiClient.deleteAllUserData(uid: uid)

        // 3. Local wipe
        logger.info("Deleting local data")
        try wipeLocalData()

        // 4. Delete the Auth account itself (implicit sign-out)
        try await authProvider.deleteCurrentUser()
        logger.info("Account deleted")
    }

    /// Removes every locally stored piece of user data while the app keeps
    /// running on the same ModelContainer (unlike `LocalDataReset`, which
    /// deletes the store file underneath a rebuilt service graph).
    private func wipeLocalData() throws {
        try deleteAll(TodoItem.self)
        try deleteAll(Meal.self)
        try deleteAll(Recipe.self)
        try deleteAll(ShoppingListItem.self)
        try deleteAll(TodoItemCategory.self)
        try deleteAll(User.self)
        try modelContext.save()

        APIKeyManager.deleteAPIKey()
        notificationCenter.removeAllPendingNotificationRequests()
        LocalDataReset.resetSyncTimestamps(defaults: defaults)
    }

    private func deleteAll<T: PersistentModel>(_ type: T.Type) throws {
        for object in try modelContext.fetch(FetchDescriptor<T>()) {
            modelContext.delete(object)
        }
    }
}
