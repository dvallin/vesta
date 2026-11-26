# Deferred Tasks & Technical Debt Plan (`PLAN.md`)

This document tracks the technical debt, data-sync improvements, and polish items identified during the TestFlight readiness audit and deferred for upcoming iterations.

---

## 1. Authentication & Session Lifecycle

### 1.1 [COMPLETED] "Forgot Password" / Password Reset Flow
- **Files:** `Vesta/Model/User/UserAuthService.swift`, `Vesta/Views/LoginView.swift`
- **Status:** Implemented `sendPasswordReset(email:)` in `UserAuthService` with error mapping and added the "Forgot Password?" alert flow in `LoginView`.

### 1.2 [COMPLETED] Clean Local Data Wipe on Sign-Out
- **Files:** `Vesta/Helpers/LocalDataReset.swift`, `Vesta/Model/User/AccountDeletionService.swift`, `Vesta/Views/User/UserProfileView.swift`, `Vesta/Views/User/UserProfileViewModel.swift`
- **Status:** Extracted `LocalDataReset.wipeInMemoryStore(...)` and updated `UserProfileViewModel.signOut()` to stop sync, push dirty changes best-effort, wipe all local SwiftData models, cancel pending notifications, and reset sync watermarks before signing out.

---

## 2. Data Model & Synchronization Debt

### 2.1 Investigate & Fix Destructive Cascade Delete Rules on SwiftData Models
- **Files:** `Vesta/Model/Recipe/Recipe.swift`, `Vesta/Model/Todos/TodoItem.swift`, `Vesta/Model/Sync/CleanupService.swift`
- **Problem:**
  1. `Recipe.meals` has `@Relationship(deleteRule: .cascade)` (`Recipe.swift:29`). Hard-deleting a `Recipe` (via 30-day `CleanupService` or when a friend unshares a recipe via `SyncRemovalResolver`) cascades and hard-deletes all associated `Meal` records, including historical completed meals.
  2. `TodoItem.meal` and `TodoItem.shoppingListItem` have `@Relationship(deleteRule: .cascade)` (`TodoItem.swift:89, 92`), whereas `Meal.todoItem` and `ShoppingListItem.todoItem` use `.nullify`. When `CleanupService.autoSoftDeleteCompletedTodos()` soft-deletes completed `TodoItem`s after 90 days (and hard-deletes them 30 days later), it cascades to delete `Meal` records, erasing historical cooking data used by `Recipe.timesCookedRecently` and `RecipeScoringService`.
- **Plan:**
  - Investigate the desired lifecycle of `Meal`, `TodoItem`, and `ShoppingListItem` after completion and deletion.
  - Change `Recipe.meals` delete rule to `.nullify`.
  - Decide whether `TodoItem.meal` / `TodoItem.shoppingListItem` should use `.nullify` or if `CleanupService.autoSoftDeleteCompletedTodos()` should exclude `TodoItem`s associated with a `Meal`.

### 2.2 Apply Sharing Preferences to Newly Created Entities
- **Files:** `Vesta/Model/Sync/EntitySharingService.swift`, `Vesta/Model/Sync/SyncService.swift`
- **Problem:** `isShared` defaults to `false` on `TodoItem`, `Recipe`, `Meal`, and `ShoppingListItem`. `entitySharingService.updateEntitySharingStatus(for: currentUser)` only runs in `VestaMainPage.onAppear` and `UserProfileViewModel.save()`. Any entity created during a session stays `isShared = false` until the user restarts the app or re-saves their profile.
- **Plan:**
  - Set `isShared` at entity creation time based on `owner`'s sharing preferences, and/or run `entitySharingService.updateEntitySharingStatus(for: currentUser)` at the start of `SyncService.performPush()` before querying dirty entities.

### 2.3 Consistent Immediate Sync Push & Notification Scheduling Across Flows
- **Files:**
  - `Vesta/Views/Recipe/RecipeDetailView/RecipeReadView.swift` (toggling `isFavorite` on line 59 does not call `modelContext.save()` or push)
  - `Vesta/Views/Recipe/AddRecipeView.swift` (`saveRecipe` does not trigger `syncService.pushLocalChanges()`)
  - `Vesta/Views/Recipe/RecipeDetailView/RecipeDetailViewModel.swift` (`save` does not trigger `syncService.pushLocalChanges()`)
  - `Vesta/Views/Recipe/RecipeListView/RecipeListViewModel.swift` (`deleteRecipes` does not trigger `syncService.pushLocalChanges()`)
  - `Vesta/Views/Meal/AddMealView/AddMealViewModel.swift` (`createMeal` does not trigger `syncService.pushLocalChanges()`)
  - `Vesta/Views/Meal/MealPlanHelper/MealPlanHelperViewModel.swift` (`acceptProposal` creates a `TodoItem` with a `dueDate` but neither schedules a local notification nor triggers `syncService.pushLocalChanges()`)
  - `Vesta/Views/Meal/MealDetailView/MealDetailViewModel.swift` (`save` does not trigger `syncService.pushLocalChanges()`)
  - `Vesta/Views/Meal/MealPlanView/MealPlanViewModel.swift` (`deleteMeal`, `markMealAsDone`, `undoMealDeletion`, `undoMealCompletion` do not trigger `syncService.pushLocalChanges()`)
  - `Vesta/Views/User/UserProfileViewModel.swift` (`save` does not trigger `syncService.pushLocalChanges()`)
- **Plan:**
  - Audit all mutation call sites and ensure `modelContext.save()`, `NotificationManager.shared.scheduleNotification`, and `Task { await syncService.pushLocalChanges() }` are consistently invoked (or centralized via domain services / debounced save listener).

### 2.4 [COMPLETED] Fix Duplicate Invite Bug & Add Unfriend Capability
- **Files:** `Vesta/Views/User/AddFriendView.swift`, `Vesta/Views/User/UserProfileView.swift`, `Vesta/Views/User/UserProfileViewModel.swift`, `Vesta/Model/User/InviteAPIClient.swift`, `Vesta/Model/Firebase/FirebaseAPIClient+Invites.swift`, `Vesta/Model/User/UserInviteService.swift`, `firestore.rules`
- **Status:** Fixed self-invite and duplicate sent/received invite checks in `AddFriendViewModel.sendInvite`, added `removeFriend` to `InviteAPIClient` / `FirebaseAPIClient+Invites` / `UserInviteService` (with local friend-entity cleanup), updated `firestore.rules` to allow removing oneself from a friend's `friendIds`, and added the unfriend UI & confirmation alert in `UserProfileView`.

### 2.5 Sync User Sharing Preferences & Category Metadata Across Devices
- **Files:** `Vesta/Model/User/User+Sync.swift`, `Vesta/Model/Todos/TodoItemCategory.swift`
- **Problem:** `User.toDTO()` does not serialize `shareMeals`, `shareShoppingItems`, or `shareTodoItemCategories`. `TodoItemCategory` is not synced as a standalone entity (only `categoryName` is synced on `TodoItem`), so category `color` and `isFreezable` are lost on secondary devices or after a local data reset.
- **Plan:**
  - Include `shareMeals`, `shareShoppingItems`, and shared category names in `User.toDTO()` / `User.update(from:)`.
  - Sync `TodoItemCategory` metadata (`name`, `color`, `isFreezable`) or embed category definitions on the `User` document.

---

## 3. Code Quality, Performance & UI Polish

1. **Gate `MigrationManager.validateRelationshipIntegrity` Behind `#if DEBUG`**
   - `MigrationManager.swift` performs 4 full-table fetches on the main actor on every `VestaMainPage.onAppear` and only `print()`s warnings. Gate behind `#if DEBUG` and switch to `os.Logger`.
2. **Replace Remaining `print()` Statements with `os.Logger`**
   - Clean up `print()` calls in `MigrationManager.swift`, `NotificationManager.swift`, `FloatingAddButton.swift`, `AutocompleteSelector.swift`, `CategoryManagementViewModel.swift`, and `NextMealView.swift`.
3. **Remove Unused Root Image Assets from App Bundle**
   - Move or remove `Vesta/appstore.png` and `Vesta/playstore.png` so Xcode's synchronized root group does not bundle them into the production `.app`.
4. **Localization Completeness**
   - Add `NSLocalizedString` / `String(localized:)` keys to newer views (`TrashBinView.swift`, `RecipeListView.swift`, `AddMealView.swift`, `LoginView.swift`) and update `Localizable.xcstrings`.
5. **UI & Swift Hygiene**
   - Avoid firing tab-switch haptic feedback on initial app launch in `VestaMainPage.swift`.
   - Replace deprecated `ActionSheet` in `TrashBinView.swift` with `.confirmationDialog`.
   - Replace force-unwraps (`modelContext!`, `dismiss!`) in ViewModels with safe unwrapping.
