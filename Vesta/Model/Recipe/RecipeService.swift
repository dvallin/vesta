import Foundation
import SwiftData

class RecipeService {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Fetch a recipe by its unique identifier
    func fetchUnique(withUID uid: String) throws -> Recipe? {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allRecipes = try modelContext.fetch(FetchDescriptor<Recipe>())
        return allRecipes.first { $0.uid == uid }
    }
    
    /// Fetch all recipes owned by a specific user
    func fetchByOwnerId(_ ownerId: String) throws -> [Recipe] {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allRecipes = try modelContext.fetch(FetchDescriptor<Recipe>())
        return allRecipes.filter { $0.owner?.uid == ownerId }
    }
}
