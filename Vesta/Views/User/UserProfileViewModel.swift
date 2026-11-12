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

    // Account deletion flow state
    var isPresentingDeleteAccountConfirmation = false
    var isPresentingDeleteAccountSheet = false
    var deleteAccountPassword: String = ""
    var deleteAccountError: String?
    var isDeletingAccount: Bool = false

    private var modelContext: ModelContext?
    private var auth: UserAuthService?
    private var sharingService: EntitySharingService?
    private var cancellables = Set<AnyCancellable>()
    private let logger = Logger(subsystem: "com.app.Vesta", category: "UserProfile")

    func configureContext(_ context: ModelContext, _ authService: UserAuthService) {
        self.modelContext = context
        self.auth = authService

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
        }
    }

    func save() {
        guard let currentUser = auth?.currentUser, let context = modelContext else { return }

        // Update user preferences
        currentUser.shareMeals = shareMeals
        currentUser.shareShoppingItems = shareShoppingItems
        currentUser.shareTodoItemCategories = selectedCategories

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

                showToast(
                    message: NSLocalizedString(
                        "Sharing preferences updated",
                        comment: "Success message for updating sharing preferences"))
            } else {
                logger.error("Sharing service not initialized")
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

    // MARK: - Sign Out & Account Deletion

    func signOut() {
        auth?.signOut()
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
            .store(in: &cancellables)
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
