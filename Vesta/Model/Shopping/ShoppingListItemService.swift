import Foundation
import SwiftData

class ShoppingListItemService {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Fetch all shopping list items
    func fetchAll() throws -> [ShoppingListItem] {
        let descriptor = FetchDescriptor<ShoppingListItem>()
        return try modelContext.fetch(descriptor)
    }

    /// Fetch a shopping list item by its unique identifier
    func fetchUnique(withUID uid: String) throws -> ShoppingListItem? {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allItems = try modelContext.fetch(FetchDescriptor<ShoppingListItem>())
        return allItems.first { $0.uid == uid }
    }

    /// Fetch multiple shopping list items by their UIDs
    func fetchMany(withUIDs uids: [String]) throws -> [ShoppingListItem] {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allItems = try modelContext.fetch(FetchDescriptor<ShoppingListItem>())
        return allItems.filter { uids.contains($0.uid) }
    }

    /// Fetch all shopping list items owned by a specific user
    func fetchByOwnerId(_ ownerId: String) throws -> [ShoppingListItem] {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allItems = try modelContext.fetch(FetchDescriptor<ShoppingListItem>())
        return allItems.filter { $0.owner?.uid == ownerId }
    }
}
