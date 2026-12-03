import Foundation
import OSLog
import SwiftData

/// Owns the ModelContainer and every service built on top of it.
///
/// App bootstrap is wrapped in this type (instead of living in `VestaApp.init`)
/// so that a container failure doesn't crash the app: `VestaApp` keeps the
/// `Result<AppServices, Error>` in state and can re-run `make()` after a
/// user-initiated retry or local-data reset.
final class AppServices {
    let container: ModelContainer
    let auth: UserAuthService
    let users: UserService
    let meals: MealService
    let todoItemCategories: TodoItemCategoryService
    let todoItems: TodoItemService
    let recipes: RecipeService
    let shoppingItems: ShoppingListItemService
    let syncService: SyncService
    let inviteService: UserInviteService
    let entitySharingService: EntitySharingService
    let cleanupService: CleanupService

    private init(
        container: ModelContainer,
        auth: UserAuthService,
        users: UserService,
        meals: MealService,
        todoItemCategories: TodoItemCategoryService,
        todoItems: TodoItemService,
        recipes: RecipeService,
        shoppingItems: ShoppingListItemService,
        syncService: SyncService,
        inviteService: UserInviteService,
        entitySharingService: EntitySharingService,
        cleanupService: CleanupService
    ) {
        self.container = container
        self.auth = auth
        self.users = users
        self.meals = meals
        self.todoItemCategories = todoItemCategories
        self.todoItems = todoItems
        self.recipes = recipes
        self.shoppingItems = shoppingItems
        self.syncService = syncService
        self.inviteService = inviteService
        self.entitySharingService = entitySharingService
        self.cleanupService = cleanupService
    }

    /// Builds the container and the full service graph. Throws if the
    /// ModelContainer cannot be created (e.g. corrupt local store).
    @MainActor
    static func make(isStoredInMemoryOnly: Bool = false) throws -> AppServices {
        let container = try ModelContainerHelper.createModelContainer(
            isStoredInMemoryOnly: isStoredInMemoryOnly)

        let modelContext = container.mainContext
        let auth = UserAuthService(modelContext: modelContext)
        let users = UserService(modelContext: modelContext)
        let todoItemCategories = TodoItemCategoryService(modelContext: modelContext)
        let meals = MealService(modelContext: modelContext)
        let todoItems = TodoItemService(modelContext: modelContext)
        let recipes = RecipeService(modelContext: modelContext)
        let shoppingItems = ShoppingListItemService(modelContext: modelContext)

        // Firebase API client for the invite service
        let firebaseApi = FirebaseAPIClient()
        let inviteService = UserInviteService(modelContext: modelContext, apiClient: firebaseApi)

        // Entity sharing service
        let entitySharingService = EntitySharingService(
            modelContext: modelContext,
            todoItemService: todoItems,
            mealService: meals,
            recipeService: recipes,
            shoppingItemService: shoppingItems
        )

        let entityProcessors = EntityProcessorCoordinator(
            modelContext: modelContext,
            users: users,
            todoItems: todoItems,
            todoItemCategories: todoItemCategories,
            meals: meals,
            recipes: recipes,
            shoppingItems: shoppingItems,
            logger: Logger(subsystem: "com.app.Vesta", category: "Synchronization")
        )

        let syncService = SyncService(
            auth: auth,
            entityProcessors: entityProcessors,
            modelContext: modelContext,
            entitySharingService: entitySharingService)

        let cleanupService = CleanupService(
            modelContext: modelContext, userAuth: auth, syncService: syncService)

        return AppServices(
            container: container,
            auth: auth,
            users: users,
            meals: meals,
            todoItemCategories: todoItemCategories,
            todoItems: todoItems,
            recipes: recipes,
            shoppingItems: shoppingItems,
            syncService: syncService,
            inviteService: inviteService,
            entitySharingService: entitySharingService,
            cleanupService: cleanupService
        )
    }
}
