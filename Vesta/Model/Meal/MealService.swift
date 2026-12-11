import Foundation
import SwiftData

class MealService {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Fetch all meals
    func fetchAll() throws -> [Meal] {
        let descriptor = FetchDescriptor<Meal>()
        return try modelContext.fetch(descriptor)
    }

    /// Fetch a meal by its unique identifier
    func fetchUnique(withUID uid: String) throws -> Meal? {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allMeals = try modelContext.fetch(FetchDescriptor<Meal>())
        return allMeals.first { $0.uid == uid }
    }

    /// Fetch a meal by its unique identifier
    func fetchMany(withUIDs uids: [String]) throws -> [Meal] {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allMeals = try modelContext.fetch(FetchDescriptor<Meal>())
        return allMeals.filter { uids.contains($0.uid) }
    }

    /// Fetch all meals owned by a specific user
    func fetchByOwnerId(_ ownerId: String) throws -> [Meal] {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allMeals = try modelContext.fetch(FetchDescriptor<Meal>())
        return allMeals.filter { $0.owner?.uid == ownerId }
    }
}
