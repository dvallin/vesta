import SwiftData
import SwiftUI

struct AddMealView: View {
    @EnvironmentObject private var auth: UserAuthService
    @EnvironmentObject private var syncService: SyncService
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query<Recipe> private var allRecipesRaw: [Recipe]
    @Query<Meal> private var allMealsRaw: [Meal]

    // Filter in computed properties to avoid SwiftData predicate issues with
    // optional property comparisons in Release builds
    private var recipes: [Recipe] {
        allRecipesRaw.filter { $0.deletedAt == nil }
    }

    private var meals: [Meal] {
        allMealsRaw.filter { $0.deletedAt == nil }
    }

    @State private var recipeViewModel = RecipeListViewModel()
    @State private var mealViewModel = AddMealViewModel()
    @State private var isSearchActive = false
    @FocusState private var isSearchFocused: Bool

    private var filteredRecipes: [Recipe] {
        recipeViewModel.filteredAndSortedRecipes(from: recipes)
    }

    var body: some View {
        @Bindable var recipeViewModel = recipeViewModel
        @Bindable var mealViewModel = mealViewModel
        NavigationStack {
            VStack(spacing: 0) {
                RecipeQuickFilterView(viewModel: recipeViewModel, recipes: recipes)
                    .padding(.top, 8)

                if filteredRecipes.isEmpty {
                    VStack(spacing: 16) {
                        Image(
                            systemName: recipeViewModel.searchText.isEmpty
                                ? "book.closed" : "magnifyingglass"
                        )
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)

                        Text(
                            recipeViewModel.searchText.isEmpty
                                ? NSLocalizedString("No recipes yet", comment: "Empty recipe list title")
                                : NSLocalizedString("No recipes found", comment: "No recipe search results")
                        )
                        .font(.title2)
                        .fontWeight(.medium)

                        Text(
                            recipeViewModel.searchText.isEmpty
                                ? NSLocalizedString("Add some recipes first to create meals", comment: "Empty add meal description")
                                : NSLocalizedString("Try adjusting your search terms or filters", comment: "Add meal search empty hint")
                        )
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(filteredRecipes) { recipe in
                            recipeButton(for: recipe)
                        }
                    }
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    SearchableNavigationBar(
                        title: NSLocalizedString("Add Meal", comment: "Add meal screen title"),
                        searchText: $recipeViewModel.searchText,
                        isSearchActive: $isSearchActive,
                        isSearchFocused: $isSearchFocused,
                        searchPlaceholder: NSLocalizedString("Search recipes...", comment: "Search recipes placeholder")
                    )
                }
            }
            .alert(
                NSLocalizedString("Error", comment: "Error alert title"),
                isPresented: $mealViewModel.showingErrorAlert
            ) {
                Button(
                    NSLocalizedString("OK", comment: "Error alert OK button"),
                    role: .cancel
                ) {}
            } message: {
                Text(mealViewModel.errorMessage)
            }
        }
        .onAppear {
            recipeViewModel.configureContext(modelContext, auth, syncService: syncService)
            mealViewModel.configureEnvironment(modelContext, dismiss, auth, syncService: syncService)

            // Set default filter to show recipes that aren't already planned
            recipeViewModel.filterMode = .notPlanned
        }
    }

    @ViewBuilder
    private func recipeButton(for recipe: Recipe) -> some View {
        Button(action: { selectRecipe(recipe) }) {
            RecipeRow(
                recipe: recipe
            )
        }
        .buttonStyle(PlainButtonStyle())
    }

    private func selectRecipe(_ recipe: Recipe) {
        Task {
            await mealViewModel.createMeal(with: recipe)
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

        for recipe in recipes {
            context.insert(recipe)
        }

        let authService = UserAuthService(modelContext: context)
        return AddMealView()
            .modelContainer(container)
            .environmentObject(authService)
    } catch {
        return Text("Failed to create ModelContainer")
    }
}
