import SwiftData
import SwiftUI

struct ShoppingListView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var auth: UserAuthService
    @EnvironmentObject private var syncService: SyncService
    @Query<ShoppingListItem> private var allShoppingItems: [ShoppingListItem]

    // Filter in computed property to avoid SwiftData predicate issues with
    // optional property comparisons in Release builds
    private var shoppingItems: [ShoppingListItem] {
        allShoppingItems.filter { $0.deletedAt == nil }
    }

    @State var viewModel: ShoppingListViewModel

    init(showPurchased: Bool = false) {
        _viewModel = State(initialValue: ShoppingListViewModel(showPurchased: showPurchased))
    }

    var body: some View {
        @Bindable var viewModel = viewModel
        NavigationStack {
            ShoppingListViewInner(
                viewModel: viewModel,
                shoppingItems: shoppingItems
            )
        }
        .sheet(item: $viewModel.selectedShoppingItem) { item in
            ShoppingItemDetailView(item: item)
        }
        .sheet(isPresented: $viewModel.isPresentingAddShoppingItemView) {
            AddShoppingItemView()
        }
        .toast(messages: $viewModel.toastMessages)
        .onAppear {
            viewModel.configureContext(modelContext, auth, syncService)
        }
    }
}

#Preview {
    do {
        let container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)

        let context = container.mainContext
        let todoItem1 = TodoItem(
            title: "Grocery Shopping", details: "Weekly groceries",
            owner: Fixtures.createUser())
        let todoItem2 = TodoItem(
            title: "Special Items", details: "For dinner party",
            owner: Fixtures.createUser())

        let items = [
            ShoppingListItem(
                name: "Milk", quantity: 1, unit: .liter, todoItem: todoItem1,
                owner: Fixtures.createUser()),
            ShoppingListItem(
                name: "Bread", quantity: 2, unit: .piece, todoItem: todoItem1,
                owner: Fixtures.createUser()),
            ShoppingListItem(
                name: "Eggs", quantity: 12, unit: .piece, todoItem: todoItem1,
                owner: Fixtures.createUser()),
            ShoppingListItem(
                name: "Wine", quantity: 2, unit: .piece, todoItem: todoItem2,
                owner: Fixtures.createUser()),
        ]

        for item in items {
            context.insert(item)
        }

        return ShoppingListView()
            .modelContainer(container)
    } catch {
        return Text("Failed to create ModelContainer")
    }
}
