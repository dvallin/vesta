import Combine
import Foundation
import SwiftData
import os

@Observable class UserProfileViewModel {
    var isPresentingAddFriendView = false
    var isPresentingInvitesView = false
    var toastMessages: [ToastMessage] = []
    var shareMeals: Bool = false
    var shareShoppingItems: Bool = false
    var selectedCategories: [TodoItemCategory] = []
    var isOnHoliday: Bool = false
    var holidayStartDate: Date? = nil
    var discoverable: Bool = false

    // Friend removal flow state
    var friendToRemove: User?
    var isPresentingRemoveFriendConfirmation = false

    // Sign-out with unsynced changes flow state
    var isPresentingUnsyncedChangesAlert = false
    var isSignOutInProgress = false

    // Account deletion flow state
    var isPresentingDeleteAccountConfirmation = false
    var isPresentingDeleteAccountSheet = false
    var deleteAccountPassword: String = ""
    var deleteAccountError: String?
    var isDeletingAccount: Bool = false

    private var modelContext: ModelContext?
    private var auth: UserAuthService?
    private var syncService: SyncService?
    private var inviteService: UserInviteService?
    private var sharingService: EntitySharingService?
    private var cancellables = Set<AnyCancellable>()
    private let logger = Logger(subsystem: "com.app.Vesta", category: "UserProfile")

    func configureContext(
        _ context: ModelContext,
        _ authService: UserAuthService,
        syncService: SyncService? = nil,
        inviteService: UserInviteService? = nil
    ) {
        self.modelContext = context
        self.auth = authService
        self.syncService = syncService
        self.inviteService = inviteService

        // Create services needed for EntitySharingService
        let todoItemService = TodoItemService(modelContext: context)
        let mealService = MealService(modelContext: context)
        let recipeService = RecipeService(modelContext: context)
        let shoppingItemService = ShoppingListItemService(modelContext: context)

        // Initialize the sharing service
        self.sharingService = EntitySharingService(
            modelContext: context,
            todoItemService: todoItemService,
            mealService: mealService,
            recipeService: recipeService,
            shoppingItemService: shoppingItemService
        )

        // Initialize sharing preferences from user data
        if let currentUser = auth?.currentUser {
            self.shareMeals = currentUser.shareMeals ?? false
            self.shareShoppingItems = currentUser.shareShoppingItems ?? false
            self.selectedCategories = currentUser.shareTodoItemCategories
            self.isOnHoliday = currentUser.isOnHoliday
            self.holidayStartDate = currentUser.holidayStartDate
            self.discoverable = currentUser.discoverable
        }
    }

    func save() {
        guard let currentUser = auth?.currentUser, let context = modelContext else { return }

        // Update user preferences
        currentUser.shareMeals = shareMeals
        currentUser.shareShoppingItems = shareShoppingItems
        currentUser.shareTodoItemCategories = selectedCategories
        currentUser.discoverable = discoverable

        // Unfreeze all frozen todo items when coming back from holiday if status changed
        if !isOnHoliday && currentUser.isOnHoliday {
            do {
                let todoItemService = TodoItemService(modelContext: context)
                let items = try todoItemService.fetchByOwnerId(currentUser.uid)
                for item in items {
                    if item.deletedAt == nil && item.isFrozen {
                        item.unfreeze(currentUser: currentUser)
                    }
                }
            } catch {
                logger.error("Failed to unfreeze todo items: \(error.localizedDescription)")
            }
        }
        currentUser.isOnHoliday = isOnHoliday
        currentUser.holidayStartDate = holidayStartDate

        currentUser.markAsDirty()

        do {
            try context.save()

            try auth?.updateUser()

            // Update sharing status on all entities
            if let sharingService = self.sharingService {
                let updatedCount = sharingService.updateEntitySharingStatus(for: currentUser)
                logger.info("Updated sharing status for \(updatedCount) entities")

                Task { await syncService?.pushLocalChanges() }

                showToast(
                    message: NSLocalizedString(
                        "Sharing preferences updated",
                        comment: "Success message for updating sharing preferences"))
            } else {
                logger.error("Sharing service not initialized")
                Task { await syncService?.pushLocalChanges() }
                showToast(
                    message: NSLocalizedString(
                        "Sharing preferences updated but entity sharing status not updated",
                        comment: "Partial success message for updating sharing preferences"))
            }
        } catch {
            logger.error("Failed to update sharing preferences: \(error.localizedDescription)")
            showToast(
                message: NSLocalizedString(
                    "Failed to update preferences",
                    comment: "Error message for updating sharing preferences"))
        }
    }

    func updateHolidayStatus(isOnHoliday: Bool) {
        let oldValue = self.isOnHoliday
        self.isOnHoliday = isOnHoliday

        if isOnHoliday && !oldValue {
            holidayStartDate = Date()
        } else if !isOnHoliday {
            holidayStartDate = nil
        }
    }

    // MARK: - Friend Management

    func confirmRemoveFriend(_ friend: User) {
        friendToRemove = friend
        isPresentingRemoveFriendConfirmation = true
    }

    func removeConfirmedFriend() {
        guard let friend = friendToRemove,
            let currentUser = auth?.currentUser,
            let inviteService = inviteService
        else {
            friendToRemove = nil
            return
        }

        friendToRemove = nil
        let friendName =
            friend.displayName
            ?? friend.email
            ?? NSLocalizedString("Friend", comment: "Default friend name")

        inviteService.removeFriend(friend: friend, currentUser: currentUser) { [weak self] success in
            guard let self = self else { return }
            if success {
                self.showToast(
                    message: String(
                        format: NSLocalizedString(
                            "Removed %@ from friends", comment: "Removed friend toast"),
                        friendName
                    )
                )
            } else {
                self.showToast(
                    message: inviteService.errorMessage
                        ?? NSLocalizedString(
                            "Failed to remove friend", comment: "Remove friend error toast")
                )
            }
        }
    }

    // MARK: - Sign Out & Account Deletion

    /// Initiates sign-out. Stops sync and attempts to flush pending changes.
    /// If the flush fails while dirty entities remain, presents a confirmation
    /// dialog instead of silently discarding them.
    @MainActor
    func signOut() async {
        guard !isSignOutInProgress else { return }
        isSignOutInProgress = true
        defer { isSignOutInProgress = false }

        // 1. Stop periodic sync and attempt to push pending dirty changes
        self.syncService?.stopSync()
        let outcome = await self.syncService?.pushLocalChanges() ?? .nothingToPush

        // 2. If the push failed and dirty entities remain, ask the user
        //    before wiping data that has not reached the server.
        if outcome == .failed, hasDirtyEntities() {
            self.isPresentingUnsyncedChangesAlert = true
            return
        }

        // 3. Push succeeded (or nothing was pending): wipe and sign out.
        await performLocalWipeAndSignOut()
    }

    /// Confirms discarding unsynced changes and completing sign-out.
    /// Called from the "Discard & Sign Out" action in the unsynced-changes alert.
    @MainActor
    func confirmDiscardAndSignOut() async {
        self.isPresentingUnsyncedChangesAlert = false
        await performLocalWipeAndSignOut()
    }

    /// Wipes the local store and signs out of Firebase Auth.
    /// Handles wipe failures by surfacing an error toast rather than proceeding
    /// to sign out with a half-wiped store.
    @MainActor
    private func performLocalWipeAndSignOut() async {
        guard let context = self.modelContext else { return }

        do {
            try LocalDataReset.wipeInMemoryStore(
                modelContext: context,
                clearAPIKey: false
            )
        } catch {
            self.logger.error(
                "Failed to wipe local data on sign out: \(error.localizedDescription)")
            self.showToast(
                message: NSLocalizedString(
                    "Failed to clear local data. Please try again.",
                    comment: "Error toast when local data wipe fails during sign out"))
            return
        }

        // Wipe succeeded — now sign out of Firebase Auth.
        self.auth?.signOut()
            .sink(
                receiveCompletion: { [weak self] completion in
                    if case .failure(let error) = completion {
                        self?.logger.error("Sign out failed: \(error.localizedDescription)")
                        self?.showToast(
                            message: NSLocalizedString(
                                "Sign out failed", comment: "Sign out error toast"))
                    }
                },
                receiveValue: {}
            )
            .store(in: &self.cancellables)
    }

    /// Returns true when any synced entity type has a locally dirty (unsynced) record.
    private func hasDirtyEntities() -> Bool {
        guard let context = modelContext else { return false }
        let types: [any PersistentModel.Type] = [
            User.self, TodoItem.self, Recipe.self, Meal.self, ShoppingListItem.self,
        ]
        for type in types {
            do {
                let count = try dirtyCount(for: type, in: context)
                if count > 0 { return true }
            } catch {
                logger.error("Failed to count dirty entities: \(error.localizedDescription)")
            }
        }
        return false
    }

    private func dirtyCount(
        for type: any PersistentModel.Type, in context: ModelContext
    ) throws -> Int {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        switch type {
        case is User.Type:
            let all = try context.fetch(FetchDescriptor<User>())
            return all.filter { $0.dirty }.count
        case is TodoItem.Type:
            let all = try context.fetch(FetchDescriptor<TodoItem>())
            return all.filter { $0.dirty }.count
        case is Recipe.Type:
            let all = try context.fetch(FetchDescriptor<Recipe>())
            return all.filter { $0.dirty }.count
        case is Meal.Type:
            let all = try context.fetch(FetchDescriptor<Meal>())
            return all.filter { $0.dirty }.count
        case is ShoppingListItem.Type:
            let all = try context.fetch(FetchDescriptor<ShoppingListItem>())
            return all.filter { $0.dirty }.count
        default:
            return 0
        }
    }

    /// Permanently deletes the account after password reauthentication.
    /// On success the auth-state listener flips the app to the login screen —
    /// nothing left to do here. On failure the sheet stays open and shows the error.
    func deleteAccount() {
        guard let context = modelContext else { return }
        guard !isDeletingAccount else { return }

        isDeletingAccount = true
        deleteAccountError = nil
        let password = deleteAccountPassword

        Task { @MainActor in
            let service = AccountDeletionService(modelContext: context)
            do {
                try await service.deleteAccount(password: password)
                // Success: signed out and back at the login screen.
            } catch {
                logger.error("Account deletion failed: \(error.localizedDescription)")
                deleteAccountError = error.localizedDescription
                isDeletingAccount = false
            }
        }
    }

    /// Resets the deletion sheet state (called when the sheet is dismissed).
    func resetDeleteAccountFlow() {
        deleteAccountPassword = ""
        deleteAccountError = nil
        isDeletingAccount = false
    }

    private func showToast(message: String) {
        let toast = ToastMessage(id: UUID(), message: message, undoAction: nil)
        toastMessages.append(toast)
    }
}
