import Foundation
import SwiftData

class TodoItemService {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Fetch a todo item by its unique identifier
    func fetchUnique(withUID uid: String) throws -> TodoItem? {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allItems = try modelContext.fetch(FetchDescriptor<TodoItem>())
        return allItems.first { $0.uid == uid }
    }

    /// Fetch all todo items owned by a specific user
    func fetchByOwnerId(_ ownerId: String) throws -> [TodoItem] {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allItems = try modelContext.fetch(FetchDescriptor<TodoItem>())
        return allItems.filter { $0.owner?.uid == ownerId }
    }
}
