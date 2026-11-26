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

        let fetchDescriptor = FetchDescriptor<TodoItemCategory>(
            predicate: #Predicate { item in item.name == trimmedName },
            sortBy: []
        )

        if let existingCategory = try? modelContext.fetch(fetchDescriptor).first {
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
        let fetchDescriptor = FetchDescriptor<TodoItemCategory>(
            predicate: #Predicate { item in
                item.name.starts(with: trimmedPrefix)
            },
            sortBy: []
        )

        return (try? modelContext.fetch(fetchDescriptor)) ?? []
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
