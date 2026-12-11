import SwiftData
import SwiftUI
import os

struct TrashBinView: View {
    @EnvironmentObject var cleanupService: CleanupService
    @EnvironmentObject var auth: UserAuthService
    @State private var isLoading = false
    @State private var lastCleanupResult: Int?
    @State private var showingCleanupAlert = false
    @State private var customThresholdDays = 30
    @State private var showingCustomThresholdSheet = false
    @State private var selectedItems: Set<String> = []
    @State private var showingBulkActions = false
    @State private var bulkOperationResult: (Int, String)?
    @State private var showingBulkResultAlert = false

    // Reactive queries for all items (filtered in computed properties to avoid
    // SwiftData predicate issues with optional property comparisons in Release builds)
    @Query(sort: \TodoItem.deletedAt) private var allTodos: [TodoItem]
    @Query(sort: \Meal.deletedAt) private var allMeals: [Meal]
    @Query(sort: \Recipe.deletedAt) private var allRecipes: [Recipe]
    @Query(sort: \ShoppingListItem.deletedAt) private var allShoppingItems: [ShoppingListItem]
    @Query(sort: \User.deletedAt) private var allUsers: [User]

    // Computed properties to filter soft-deleted items
    private var deletedTodos: [TodoItem] {
        allTodos.filter { $0.deletedAt != nil }
    }

    private var deletedMeals: [Meal] {
        allMeals.filter { $0.deletedAt != nil }
    }

    private var deletedRecipes: [Recipe] {
        allRecipes.filter { $0.deletedAt != nil }
    }

    private var deletedShoppingItems: [ShoppingListItem] {
        allShoppingItems.filter { $0.deletedAt != nil }
    }

    private var deletedUsers: [User] {
        allUsers.filter { $0.deletedAt != nil }
    }

    private let logger = Logger(subsystem: "com.app.Vesta", category: "TrashBin")

    // Computed property to combine all soft-deleted items
    private var softDeletedItems: [SoftDeletedItem] {
        var items: [SoftDeletedItem] = []
        let threshold = cleanupService.defaultCleanupThreshold

        // Convert each entity type to SoftDeletedItem
        items.append(
            contentsOf: deletedTodos.map {
                SoftDeletedItem(entity: $0, cleanupThreshold: threshold)
            })
        items.append(
            contentsOf: deletedMeals.map {
                SoftDeletedItem(entity: $0, cleanupThreshold: threshold)
            })
        items.append(
            contentsOf: deletedRecipes.map {
                SoftDeletedItem(entity: $0, cleanupThreshold: threshold)
            })
        items.append(
            contentsOf: deletedShoppingItems.map {
                SoftDeletedItem(entity: $0, cleanupThreshold: threshold)
            })
        items.append(
            contentsOf: deletedUsers.map {
                SoftDeletedItem(entity: $0, cleanupThreshold: threshold)
            })

        // Sort by deletedAt date (most recent first)
        return items.sorted { $0.deletedAt > $1.deletedAt }
    }

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    Section {
                        HStack {
                            ProgressView()
                                .scaleEffect(0.8)
                            Text(NSLocalizedString("Loading trash bin...", comment: "Loading trash bin message"))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                } else {
                    trashBinSection
                    informationSection
                }

                if let lastResult = lastCleanupResult {
                    Section(NSLocalizedString("Last Cleanup Result", comment: "Last cleanup section header")) {
                        HStack {
                            Image(
                                systemName: lastResult > 0
                                    ? "checkmark.circle.fill" : "info.circle.fill"
                            )
                            .foregroundColor(lastResult > 0 ? .green : .blue)
                            Text(String(format: NSLocalizedString("Deleted %d items", comment: "Cleanup deleted items count"), lastResult))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle(NSLocalizedString("Trash Bin", comment: "Trash bin screen title"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !softDeletedItems.isEmpty && !selectedItems.isEmpty {
                        Button(NSLocalizedString("Actions", comment: "Bulk actions button")) {
                            showingBulkActions = true
                        }
                    }
                }
            }
            .refreshable {
                // Data is now reactive through @Query - no manual refresh needed
            }
            .onAppear {
                // Data is now reactive through @Query - no manual refresh needed
            }
            .alert(NSLocalizedString("Cleanup Completed", comment: "Cleanup completed alert title"), isPresented: $showingCleanupAlert) {
                Button(NSLocalizedString("OK", comment: "OK button")) {}
            } message: {
                if let result = lastCleanupResult {
                    Text(String(format: NSLocalizedString("Successfully cleaned up %d items.", comment: "Cleanup success message"), result))
                }
            }
            .sheet(isPresented: $showingCustomThresholdSheet) {
                CustomCleanupSheet(
                    thresholdDays: $customThresholdDays,
                    onPerformCleanup: performCustomCleanup
                )
            }
            .confirmationDialog(
                NSLocalizedString("Bulk Actions", comment: "Bulk actions dialog title"),
                isPresented: $showingBulkActions,
                titleVisibility: .visible
            ) {
                Button(
                    String(
                        format: NSLocalizedString("Delete %d Selected", comment: "Delete selected items"),
                        selectedItems.count
                    ),
                    role: .destructive
                ) {
                    performBulkDelete()
                }
                Button(
                    String(
                        format: NSLocalizedString("Restore %d Selected", comment: "Restore selected items"),
                        selectedItems.count
                    )
                ) {
                    performBulkRestore()
                }
                Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
            } message: {
                Text(String(format: NSLocalizedString("Selected %d items", comment: "Selected items count"), selectedItems.count))
            }
            .alert(NSLocalizedString("Bulk Operation Completed", comment: "Bulk operation completed alert title"), isPresented: $showingBulkResultAlert) {
                Button(NSLocalizedString("OK", comment: "OK button")) {}
            } message: {
                if let (count, operation) = bulkOperationResult {
                    Text(String(format: NSLocalizedString("Successfully %@ %d items.", comment: "Bulk operation success"), operation, count))
                }
            }
        }
    }

    private var trashBinSection: some View {
        Section {
            if softDeletedItems.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "trash")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)

                    VStack(spacing: 4) {
                        Text(NSLocalizedString("Trash bin is empty", comment: "Trash bin empty title"))
                            .font(.headline)
                            .foregroundColor(.secondary)
                        Text(NSLocalizedString("Deleted items will appear here", comment: "Trash bin empty description"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            } else {
                ForEach(groupedItems.keys.sorted(), id: \.self) { entityType in
                    if let items = groupedItems[entityType] {
                        trashGroupSection(entityType: entityType, items: items)
                    }
                }
            }
        } header: {
            if !softDeletedItems.isEmpty {
                HStack {
                    Text(String(format: NSLocalizedString("Deleted Items (%d)", comment: "Deleted items section header"), softDeletedItems.count))
                    Spacer()
                    if !selectedItems.isEmpty {
                        Text(String(format: NSLocalizedString("%d selected", comment: "Selected items count short"), selectedItems.count))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    private func trashGroupSection(entityType: String, items: [SoftDeletedItem]) -> some View {
        Section(NSLocalizedString(entityType, comment: "Entity type section header")) {
            ForEach(items) { item in
                TrashItemRow(
                    item: item,
                    isSelected: selectedItems.contains(item.uid),
                    onToggleSelection: { toggleSelection(for: item) }
                )
            }
        }
    }

    private var informationSection: some View {
        Section(NSLocalizedString("Information", comment: "Trash bin information section")) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(NSLocalizedString("Trash Bin", comment: "Trash bin info header"))
                        .font(.headline)
                    Text(
                        NSLocalizedString("Deleted items are moved here and kept for 30 days before being permanently removed. Cleanup happens automatically once a day.", comment: "Trash bin retention info")
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(NSLocalizedString("Completed Item Cleanup", comment: "Completed cleanup info header"))
                        .font(.headline)
                    Text(
                        NSLocalizedString("Completed items are automatically moved to the trash bin after 90 days.", comment: "Completed cleanup retention info")
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var groupedItems: [String: [SoftDeletedItem]] {
        Dictionary(grouping: softDeletedItems) { item in
            switch item.entityType {
            case "Meal":
                return NSLocalizedString("Meals", comment: "Trash bin group meals")
            case "Recipe":
                return NSLocalizedString("Recipes", comment: "Trash bin group recipes")
            case "TodoItem":
                return NSLocalizedString("Todo Items", comment: "Trash bin group todo items")
            case "ShoppingListItem":
                return NSLocalizedString("Shopping Items", comment: "Trash bin group shopping items")
            case "User":
                return NSLocalizedString("Users", comment: "Trash bin group users")
            default:
                return item.entityType
            }
        }
    }

    private var eligibleItemsCount: Int {
        softDeletedItems.filter { $0.isEligibleForCleanup }.count
    }

    private func toggleSelection(for item: SoftDeletedItem) {
        if selectedItems.contains(item.uid) {
            selectedItems.remove(item.uid)
        } else {
            selectedItems.insert(item.uid)
        }
    }

    private func performCleanupEligibleItems() {
        Task {
            isLoading = true
            defer {
                isLoading = false
            }

            let result = await cleanupService.performCleanup()
            lastCleanupResult = result
            showingCleanupAlert = true

            logger.info("Manual cleanup completed, deleted \(result) items")
        }
    }

    private func performCustomCleanup() {
        Task {
            isLoading = true
            defer {
                isLoading = false
                showingCustomThresholdSheet = false
            }

            let result = await cleanupService.performCleanup(afterDays: customThresholdDays)
            lastCleanupResult = result
            showingCleanupAlert = true

            logger.info(
                "Custom cleanup completed with \(customThresholdDays) day threshold, deleted \(result) items"
            )
        }
    }

    private func performBulkDelete() {
        guard !selectedItems.isEmpty else { return }

        Task {
            isLoading = true
            defer { isLoading = false }

            let deletedCount = await cleanupService.bulkDelete(
                itemUIDs: Array(selectedItems))
            bulkOperationResult = (deletedCount, "permanently deleted")
            showingBulkResultAlert = true
            selectedItems.removeAll()

            logger.info("Bulk delete completed, deleted \(deletedCount) items")
        }
    }

    private func performBulkRestore() {
        guard !selectedItems.isEmpty, let currentUser = auth.currentUser else {
            return
        }

        Task {
            isLoading = true
            defer { isLoading = false }

            let restoredCount = await cleanupService.bulkRestore(
                itemUIDs: Array(selectedItems), currentUser: currentUser)
            bulkOperationResult = (restoredCount, "restored")
            showingBulkResultAlert = true
            selectedItems.removeAll()

            logger.info(
                "Bulk restore completed, restored \(restoredCount) items")
        }
    }
}

struct TrashItemRow: View {
    let item: SoftDeletedItem
    let isSelected: Bool
    let onToggleSelection: () -> Void

    var body: some View {
        HStack {
            Button(action: onToggleSelection) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(isSelected ? .blue : .secondary)
            }
            .buttonStyle(PlainButtonStyle())

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName)
                    .font(.headline)
                    .lineLimit(1)

                HStack {
                    Text(String(format: NSLocalizedString("Deleted %@", comment: "Deleted at relative date"), formatDeletedDate(item.deletedAt)))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Spacer()

                    if item.isEligibleForCleanup {
                        Text(NSLocalizedString("Ready for cleanup", comment: "Eligible for cleanup badge"))
                            .font(.caption)
                            .foregroundColor(.red)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.1))
                            .cornerRadius(4)
                    } else {
                        Text(String(format: NSLocalizedString("%d days left", comment: "Days until cleanup"), item.daysUntilCleanup))
                            .font(.caption)
                            .foregroundColor(.blue)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.1))
                            .cornerRadius(4)
                    }
                }
            }

            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onToggleSelection()
        }
    }

    private func formatDeletedDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

}

struct CustomCleanupSheet: View {
    @Binding var thresholdDays: Int
    @State private var isLoading: Bool = false
    let onPerformCleanup: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var cleanupService: CleanupService
    @State private var previewItems: [SoftDeletedItem] = []
    @State private var isLoadingPreview = false

    var body: some View {
        NavigationStack {
            List {
                Section(NSLocalizedString("Threshold", comment: "Cleanup threshold section")) {
                    HStack {
                        Text(NSLocalizedString("Days:", comment: "Cleanup threshold days label"))
                        Spacer()
                        TextField(NSLocalizedString("Days", comment: "Days text field"), value: $thresholdDays, format: .number)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .frame(width: 80)
                            .onChange(of: thresholdDays) { _, _ in
                                updatePreview()
                            }
                    }

                    Text(
                        String(format: NSLocalizedString("Items deleted more than %d days ago will be permanently removed.", comment: "Custom cleanup threshold explanation"), thresholdDays)
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                }

                Section(NSLocalizedString("Preview", comment: "Cleanup preview section")) {
                    if isLoadingPreview {
                        HStack {
                            ProgressView()
                                .scaleEffect(0.8)
                            Text(NSLocalizedString("Calculating...", comment: "Calculating cleanup preview"))
                                .foregroundColor(.secondary)
                        }
                    } else {
                        let eligibleItems = previewItems.filter { $0.isEligibleForCleanup }
                        let remainingItems = previewItems.filter { !$0.isEligibleForCleanup }

                        if eligibleItems.isEmpty && remainingItems.isEmpty {
                            Text(NSLocalizedString("No deleted items found", comment: "No deleted items message"))
                                .foregroundColor(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(String(format: NSLocalizedString("Will be deleted: %d items", comment: "Will be deleted count"), eligibleItems.count))
                                    .foregroundColor(.red)
                                Text(String(format: NSLocalizedString("Will remain: %d items", comment: "Will remain count"), remainingItems.count))
                                    .foregroundColor(.blue)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle(NSLocalizedString("Custom Cleanup", comment: "Custom cleanup title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(NSLocalizedString("Cancel", comment: "Cancel button")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(NSLocalizedString("Cleanup", comment: "Cleanup button")) {
                        onPerformCleanup()
                    }
                    .disabled(isLoading || previewItems.filter { $0.isEligibleForCleanup }.isEmpty)
                }
            }
            .onAppear {
                updatePreview()
            }
        }
    }

    private func updatePreview() {
        Task {
            isLoadingPreview = true
            defer { isLoadingPreview = false }

            previewItems = await cleanupService.getAllSoftDeletedItems(afterDays: thresholdDays)
        }
    }
}

#Preview {
    do {
        let container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let auth = UserAuthService(modelContext: context)
        let users = UserService(modelContext: context)
        let todoItemCategories = TodoItemCategoryService(modelContext: context)
        let meals = MealService(modelContext: context)
        let todoItems = TodoItemService(modelContext: context)
        let recipes = RecipeService(modelContext: context)
        let shoppingItems = ShoppingListItemService(modelContext: context)
        let entityProcessors = EntityProcessorCoordinator(
            modelContext: context,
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
            modelContext: context
        )
        let cleanupService = CleanupService(
            modelContext: context, userAuth: auth, syncService: syncService)

        return TrashBinView()
            .environmentObject(cleanupService)
            .environmentObject(auth)
    } catch {
        return Text("Failed to create ModelContainer")
    }
}
