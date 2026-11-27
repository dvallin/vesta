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

### 2.2 [COMPLETED] Apply Sharing Preferences to Newly Created Entities
- **Files:** `Vesta/Model/Sync/EntitySharingService.swift`, `Vesta/Model/Sync/SyncService.swift`, `Vesta/Helpers/AppServices.swift`, `Vesta/Model/Todos/TodoItem.swift`, `Vesta/Model/Recipe/Recipe.swift`, `Vesta/Model/Meal/Meal.swift`, `Vesta/Model/Shopping/ShoppingListItem.swift`
- **Status:** Entities now initialize `isShared` from their `owner`'s sharing preferences on creation, and `SyncService.performPush()` runs `entitySharingService.updateEntitySharingStatus(for: currentUser)` before collecting dirty entities so every push reflects current sharing rules.

### 2.3 [COMPLETED] Consistent Immediate Sync Push & Notification Scheduling Across Flows
- **Files:** `RecipeReadView.swift`, `AddRecipeView.swift`, `RecipeDetailView.swift`, `RecipeDetailViewModel.swift`, `RecipeListView.swift`, `RecipeListViewModel.swift`, `RecipeGenerationView.swift`, `RecipeGenerationViewModel.swift`, `AddMealView.swift`, `AddMealViewModel.swift`, `MealDetailView.swift`, `MealDetailViewModel.swift`, `MealPlanView.swift`, `MealPlanViewModel.swift`, `MealPlanHelperView.swift`, `MealPlanHelperViewModel.swift`, `TodoListViewModel.swift`, `ShoppingListViewModel.swift`, `UserProfileViewModel.swift`, `CategoryManagementView.swift`, `CategoryManagementViewModel.swift`
- **Status:** Added `modelContext.save()`, `NotificationManager.shared.scheduleNotification`, and `Task { await syncService.pushLocalChanges() }` across all mutation flows.

### 2.4 [COMPLETED] Fix Duplicate Invite Bug & Add Unfriend Capability
- **Files:** `Vesta/Views/User/AddFriendView.swift`, `Vesta/Views/User/UserProfileView.swift`, `Vesta/Views/User/UserProfileViewModel.swift`, `Vesta/Model/User/InviteAPIClient.swift`, `Vesta/Model/Firebase/FirebaseAPIClient+Invites.swift`, `Vesta/Model/User/UserInviteService.swift`, `firestore.rules`
- **Status:** Fixed self-invite and duplicate sent/received invite checks in `AddFriendViewModel.sendInvite`, added `removeFriend` to `InviteAPIClient` / `FirebaseAPIClient+Invites` / `UserInviteService` (with local friend-entity cleanup), updated `firestore.rules` to allow removing oneself from a friend's `friendIds`, and added the unfriend UI & confirmation alert in `UserProfileView`.

### 2.5 [COMPLETED] Sync User Sharing Preferences & Category Metadata Across Devices
- **Files:** `Vesta/Model/User/User+Sync.swift`, `Vesta/Model/Todos/TodoItemCategory.swift`, `Vesta/Model/Todos/TodoItemCategoryService.swift`, `Vesta/Model/Sync/EntityProcessors/UserEntityProcessor.swift`, `Vesta/Model/Sync/EntityProcessors/EntityProcessorCoordinator.swift`, `Vesta/Model/Sync/SyncService.swift`
- **Status:** `User.toDTO()` and `SyncService` now serialize `shareMeals`, `shareShoppingItems`, `shareTodoItemCategoryNames`, and `TodoItemCategory` metadata (`name`, `color`, `isFreezable`), and `UserEntityProcessor` reconciles category metadata and shared category relationships on pull.

---

## 3. [COMPLETED] Code Quality, Performance & UI Polish

1. **[COMPLETED] Gate `MigrationManager.validateRelationshipIntegrity` Behind `#if DEBUG`**
   - `MigrationManager.swift` now gates full-table relationship integrity validation behind `#if DEBUG` and uses `os.Logger` for all logs.
2. **[COMPLETED] Replace Remaining `print()` Statements with `os.Logger`**
   - Replaced `print()` calls in `MigrationManager.swift`, `NotificationManager.swift`, `CategoryManagementViewModel.swift` with `os.Logger`, and removed unnecessary `print()` calls from preview blocks.
3. **[COMPLETED] Remove Unused Root Image Assets from App Bundle**
   - Moved `Vesta/appstore.png` and `Vesta/playstore.png` into `Vesta/Preview Content/Unused Assets/` so they are excluded from the production app bundle.
4. **[COMPLETED] Localization Completeness**
   - Added `NSLocalizedString` keys to `TrashBinView.swift`, `RecipeListView.swift`, `AddMealView.swift`, `CategoryManagementView.swift`, and `TodoList` views, and programmatically updated `Localizable.xcstrings` with all required English strings (including proper positional `%1$@` / `%2$d` format specifiers for multi-argument format strings).
5. **[COMPLETED] UI & Swift Hygiene**
   - Removed `.onAppear` haptic feedback triggers on initial app launch from `VestaMainPage.swift` tab items.
   - Replaced deprecated `ActionSheet` in `TrashBinView.swift` with `.confirmationDialog`.
   - Replaced force-unwraps (`modelContext!`, `dismiss!`) in `TodoListViewModel`, `ShoppingListViewModel`, `TodoItemDetailViewModel`, and `AddTodoItemViewModel` with safe unwrapping.
