import Foundation
import SwiftData

class TodoItemCategoryService {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func fetchOrCreate(named name: String) -> TodoItemCategory? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let fetchDescriptor = FetchDescriptor<TodoItemCategory>(
            sortBy: []
        )
        
        let allCategories = (try? modelContext.fetch(fetchDescriptor)) ?? []
        if let existingCategory = allCategories.first(where: { $0.name == trimmedName }) {
            return existingCategory
        } else {
            let newCategory = TodoItemCategory(name: trimmedName)
            modelContext.insert(newCategory)
            return newCategory
        }
    }

    func fetchAllCategories() -> [TodoItemCategory] {
        let fetchDescriptor = FetchDescriptor<TodoItemCategory>(
            sortBy: [SortDescriptor(\.name)]
        )
        return (try? modelContext.fetch(fetchDescriptor)) ?? []
    }

    func findMatchingCategories(startingWith prefix: String) -> [TodoItemCategory] {
        let trimmedPrefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let fetchDescriptor = FetchDescriptor<TodoItemCategory>(
            sortBy: []
        )

        let allCategories = (try? modelContext.fetch(fetchDescriptor)) ?? []
        return allCategories.filter { $0.name.starts(with: trimmedPrefix) }
    }

    /// Upserts category definitions (name, color, isFreezable) from synced User DTO payloads.
    func reconcileCategories(from dtos: [[String: Any]]) {
        for dto in dtos {
            guard let name = dto["name"] as? String else { continue }
            guard let category = fetchOrCreate(named: name) else { continue }

            if dto.keys.contains("color") {
                category.color = dto["color"] as? String
            }
            if let isFreezable = dto["isFreezable"] as? Bool {
                category.isFreezable = isFreezable
            }
        }
    }
}
