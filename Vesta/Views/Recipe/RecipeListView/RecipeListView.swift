import SwiftData
import SwiftUI

enum RecipeSortOption: String, CaseIterable, Identifiable {
    case title
    case recentlyAdded
    case timesCookedRecently
    case seasonality
    case cookingTime

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .title: return NSLocalizedString("Title", comment: "")
        case .recentlyAdded: return NSLocalizedString("Recently Added", comment: "")
        case .timesCookedRecently: return NSLocalizedString("Times Cooked", comment: "")
        case .seasonality: return NSLocalizedString("Seasonality", comment: "")
        case .cookingTime: return NSLocalizedString("Cooking Time", comment: "")
        }
    }
}

struct RecipeListView: View {
    @EnvironmentObject private var auth: UserAuthService
    @EnvironmentObject private var syncService: SyncService
    @Environment(\.modelContext) private var modelContext
    @Query<Recipe> private var allRecipes: [Recipe]

    // Filter in computed property to avoid SwiftData predicate issues with
    // optional property comparisons in Release builds
    private var recipes: [Recipe] {
        allRecipes.filter { $0.deletedAt == nil }
    }

    @State private var viewModel = RecipeListViewModel()
    @State private var isSearchActive = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var viewModel = viewModel
        NavigationStack {
            VStack(spacing: 0) {
                RecipeQuickFilterView(viewModel: viewModel, recipes: recipes)
                    .padding(.top, 8)

                ZStack {
                    if filteredAndSortedRecipes.isEmpty {
                        VStack(spacing: 16) {
                            Image(
                                systemName: viewModel.searchText.isEmpty
                                    ? "book.closed" : "magnifyingglass"
                            )
                            .font(.system(size: 48))
                            .foregroundColor(.secondary)

                            Text(
                                viewModel.searchText.isEmpty
                                    ? NSLocalizedString("No recipes yet", comment: "Empty recipe list title")
                                    : NSLocalizedString("No recipes found", comment: "No recipe search results")
                            )
                            .font(.title2)
                            .fontWeight(.medium)

                            Text(
                                viewModel.searchText.isEmpty
                                    ? NSLocalizedString("Start building your recipe collection", comment: "Empty recipe list description")
                                    : NSLocalizedString("Try adjusting your search terms", comment: "Recipe search empty state hint")
                            )
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)

                            if viewModel.searchText.isEmpty {
                                Button(NSLocalizedString("Add Your First Recipe", comment: "Add first recipe button")) {
                                    viewModel.isPresentingAddRecipeView = true
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .padding()
                    } else {
                        RecipeList(
                            recipes: filteredAndSortedRecipes,
                            onDeleteRecipes: deleteRecipes
                        )
                    }

                    FloatingAddButton {
                        viewModel.isPresentingAddRecipeView = true
                    }
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    SearchableNavigationBar(
                        title: NSLocalizedString("Recipes", comment: "Recipes screen title"),
                        searchText: $viewModel.searchText,
                        isSearchActive: $isSearchActive,
                        isSearchFocused: $isSearchFocused,
                        searchPlaceholder: NSLocalizedString("Search recipes...", comment: "Search recipes placeholder")
                    )
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    if !isSearchActive {
                        Menu {
                            ForEach(RecipeSortOption.allCases) { option in
                                Button {
                                    viewModel.sortOption = option
                                } label: {
                                    HStack {
                                        Label(
                                            option.displayName,
                                            systemImage: sortOptionIcon(for: option))
                                        if viewModel.sortOption == option {
                                            Spacer()
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label(NSLocalizedString("Sort", comment: "Sort menu button"), systemImage: "arrow.up.arrow.down.circle")
                        }
                        .labelStyle(IconOnlyLabelStyle())
                        .transition(.scale.combined(with: .opacity))
                    }
                }
            }
        }
        .sheet(isPresented: $viewModel.isPresentingAddRecipeView) {
            AddRecipeView()
        }
        .onAppear {
            viewModel.configureContext(modelContext, auth, syncService: syncService)
        }
    }

    private var filteredAndSortedRecipes: [Recipe] {
        viewModel.filteredAndSortedRecipes(from: recipes)
    }

    private func deleteRecipes(offsets: IndexSet) {
        withAnimation {
            if viewModel.deleteRecipes(offsets: offsets, from: filteredAndSortedRecipes) {
                HapticFeedbackManager.shared.generateImpactFeedback(style: .heavy)
            }
        }
    }

    private func sortOptionIcon(for option: RecipeSortOption) -> String {
        switch option {
        case .title:
            return "textformat"
        case .recentlyAdded:
            return "clock"
        case .timesCookedRecently:
            return "flame"
        case .seasonality:
            return "leaf"
        case .cookingTime:
            return "timer"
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
        ]

        for recipe in recipes {
            context.insert(recipe)
        }

        return RecipeListView()
            .modelContainer(container)
    } catch {
        return Text("Failed to create ModelContainer")
    }
}
