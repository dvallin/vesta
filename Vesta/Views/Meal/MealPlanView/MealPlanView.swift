import SwiftData
import SwiftUI

struct MealPlanView: View {
    @EnvironmentObject private var auth: UserAuthService
    @EnvironmentObject private var syncService: SyncService
    @Environment(\.modelContext) private var modelContext
    @Query<Meal> private var allMeals: [Meal]

    // Filter in computed property to avoid SwiftData predicate issues with
    // optional property comparisons in Release builds
    private var meals: [Meal] {
        allMeals.filter { $0.deletedAt == nil }
    }

    @State var viewModel = MealPlanViewModel()

    var body: some View {
        @Bindable var viewModel = viewModel
        NavigationStack {
            MealPlanViewInner(
                viewModel: viewModel,
                meals: meals
            )
        }
        .sheet(item: $viewModel.selectedMeal) { meal in
            MealDetailView(meal: meal)
        }
        .sheet(isPresented: $viewModel.isPresentingAddMealView) {
            AddMealView()
        }
        .sheet(isPresented: $viewModel.isPresentingShoppingListGenerator) {
            ShoppingListGeneratorView(meals: viewModel.filteredMeals(from: meals))
        }
        .toast(messages: $viewModel.toastMessages)
        .onAppear {
            viewModel.configureContext(modelContext, auth, syncService: syncService)
        }
    }
}

#Preview {
    do {
        let container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext

        let user = Fixtures.createUser()
        let recipes = [
            Fixtures.bolognese(owner: user),
            Fixtures.curry(owner: user),
            Recipe(title: "Apple Pie", details: "Classic dessert", owner: user),
        ]

        // Insert recipes
        for recipe in recipes {
            context.insert(recipe)
        }

        // Create todo items with different dates
        let calendar = Calendar.current
        let today = Date()

        let todoItems = [
            TodoItem(
                title: "Cook Spaghetti",
                details: "Dinner",
                dueDate: calendar.date(byAdding: .day, value: 1, to: today),
                owner: user
            ),
            TodoItem(
                title: "Make Curry",
                details: "Lunch",
                dueDate: calendar.date(byAdding: .day, value: 2, to: today),
                owner: user
            ),
            TodoItem(
                title: "Bake Apple Pie",
                details: "Dessert",
                dueDate: calendar.date(byAdding: .day, value: 1, to: today),
                owner: user
            ),
        ]

        for todoItem in todoItems {
            context.insert(todoItem)
        }

        let meals = [
            Meal(
                scalingFactor: 1.0, todoItem: todoItems[0], recipe: recipes[0], mealType: .dinner,
                owner: user),
            Meal(
                scalingFactor: 2.0, todoItem: todoItems[1], recipe: recipes[1], mealType: .lunch,
                owner: user),
            Meal(
                scalingFactor: 1.5, todoItem: todoItems[2], recipe: recipes[2], mealType: .dinner,
                owner: user),
        ]

        for meal in meals {
            context.insert(meal)
        }

        let authService = UserAuthService(modelContext: context)
        return MealPlanView()
            .modelContainer(container)
            .environmentObject(authService)
    } catch {
        return Text("Failed to create ModelContainer")
    }
}
