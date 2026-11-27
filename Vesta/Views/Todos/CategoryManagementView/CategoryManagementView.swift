import SwiftData
import SwiftUI

struct CategoryManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: UserAuthService
    @EnvironmentObject private var syncService: SyncService
    @Query(sort: \TodoItemCategory.name) var categories: [TodoItemCategory]

    @State private var viewModel = CategoryManagementViewModel()

    var body: some View {
        @Bindable var viewModel = viewModel
        NavigationStack {
            List {
                ForEach(categories) { category in
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(category.name)
                                .font(.headline)
                        }

                        Spacer()

                        Toggle(
                            isOn: Binding(
                                get: { category.isFreezable },
                                set: { newValue in
                                    viewModel.toggleFreezable(
                                        category: category, isFreezable: newValue)
                                }
                            )
                        ) {
                            Text(NSLocalizedString("Freezable", comment: "Category freezable toggle"))
                                .font(.subheadline)
                        }
                        .frame(width: 120)

                        Button(action: {
                            viewModel.categoryToEdit = category
                            viewModel.newCategoryName = category.name
                            viewModel.showingEditAlert = true
                        }) {
                            Image(systemName: "pencil")
                                .foregroundColor(.blue)
                        }
                        .buttonStyle(BorderlessButtonStyle())
                    }
                    .padding(.vertical, 6)
                }
                .onDelete(perform: deleteCategories)
            }
            .navigationTitle(NSLocalizedString("Manage Categories", comment: "Manage categories title"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(NSLocalizedString("Close", comment: "Close button")) {
                        dismiss()
                    }
                }
            }
            .alert(
                NSLocalizedString("Edit Category", comment: "Edit category alert title"),
                isPresented: $viewModel.showingEditAlert
            ) {
                TextField(
                    NSLocalizedString("Category name", comment: "Category name text field"),
                    text: $viewModel.newCategoryName)
                Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
                Button(NSLocalizedString("Save", comment: "Save button")) {
                    if !viewModel.newCategoryName.isEmpty,
                        let category = viewModel.categoryToEdit
                    {
                        viewModel.editCategory(category, newName: viewModel.newCategoryName)
                    }
                }
            }
            .alert(
                NSLocalizedString("Delete Category", comment: "Delete category alert title"),
                isPresented: $viewModel.showingDeleteAlert
            ) {
                Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
                Button(NSLocalizedString("Delete", comment: "Delete button"), role: .destructive) {
                    // Handle deletion from the current selection
                    if let category = viewModel.categoryToDelete {
                        viewModel.deleteCategory(category)
                    }
                }
            } message: {
                Text(NSLocalizedString("Are you sure you want to delete this category?", comment: "Delete category confirmation"))
            }
            .alert(
                NSLocalizedString("Cannot Delete Category", comment: "Cannot delete category alert title"),
                isPresented: $viewModel.showingCannotDeleteAlert
            ) {
                Button(NSLocalizedString("OK", comment: "OK button"), role: .cancel) {}
            } message: {
                Text(NSLocalizedString("This category contains todo items and cannot be deleted.", comment: "Cannot delete category explanation"))
            }
        }
        .onAppear {
            viewModel.configureContext(modelContext, auth: auth, syncService: syncService)
        }
    }

    private func deleteCategories(at offsets: IndexSet) {
        let categoriesToDelete = offsets.map { categories[$0] }

        // Check if any category has todo items (can't be deleted)
        for category in categoriesToDelete {
            if !viewModel.canDeleteCategory(category) {
                viewModel.showCannotDeleteAlert(category: category)
                return
            }
        }

        // If we can delete multiple categories at once, do it
        if categoriesToDelete.count > 1 {
            viewModel.deleteCategories(categories: categories, at: offsets)
        } else if let category = categoriesToDelete.first {
            // For a single category, show confirmation dialog
            viewModel.categoryToDelete = category
            viewModel.showingDeleteAlert = true
        }
    }
}

struct CategoryManagementView_Previews: PreviewProvider {
    static var previews: some View {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try! ModelContainer(for: TodoItemCategory.self, configurations: config)

        // Add some sample categories
        let categories: [(String, Bool)] = [
            ("Work", false),
            ("Personal", false),
            ("Shopping", true),
            ("Groceries", true),
        ]
        for (categoryName, isFreezable) in categories {
            let category = TodoItemCategory(
                name: categoryName, isFreezable: isFreezable)
            container.mainContext.insert(category)
        }

        return CategoryManagementView()
            .modelContainer(container)
    }
}
