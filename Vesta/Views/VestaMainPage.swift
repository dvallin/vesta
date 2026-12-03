import SwiftUI
import os

struct VestaMainPage: View {
    @EnvironmentObject var auth: UserAuthService
    @EnvironmentObject var syncService: SyncService
    @EnvironmentObject var entitySharingService: EntitySharingService
    @EnvironmentObject var cleanupService: CleanupService
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    private let logger = Logger(subsystem: "com.app.Vesta", category: "MainPage")

    var body: some View {
        if let currentUser = auth.currentUser {
            TabView {
                TodoListView().tabItem {
                    Label(NSLocalizedString("Today", comment: "Tab title today"), systemImage: "list.bullet")
                }
                MealPlanView().tabItem {
                    Label(NSLocalizedString("Meals", comment: "Tab title meals"), systemImage: "fork.knife")
                }
                RecipeListView().tabItem {
                    Label(NSLocalizedString("Recipes", comment: "Tab title recipes"), systemImage: "book")
                }
                ShoppingListView(
                    showPurchased: false
                ).tabItem {
                    Label(NSLocalizedString("Shopping", comment: "Tab title shopping"), systemImage: "cart")
                }
                UserProfileView().tabItem {
                    Label(NSLocalizedString("Profile", comment: "Tab title profile"), systemImage: "person.circle")
                }
            }
            .onAppear {
                // Validate Data Model -- this checks for broken relationships
                MigrationManager.migrate(
                    in: modelContext, currentUser: currentUser)

                // Apply sharing settings to all entities
                let updatedCount = entitySharingService.updateEntitySharingStatus(for: currentUser)
                logger.info("Initial sharing status update affected \(updatedCount) entities")

                // Start synchronization with remote server
                syncService.startSync()

                // Start periodic cleanup of old deleted entities
                cleanupService.startPeriodicCleanup()
            }
            .onDisappear {
                syncService.stopSync()
                cleanupService.stopPeriodicCleanup()
            }
            .onChange(of: scenePhase) { oldPhase, newPhase in
                if newPhase == .background {
                    // Make sure changes are synced when going to background
                    Task { await syncService.pushLocalChanges() }
                }
            }
        } else {
            LoginView()
        }
    }
}
