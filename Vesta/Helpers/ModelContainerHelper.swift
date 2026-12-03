import Foundation
import SwiftData

class ModelContainerHelper {
    static let schema = Schema([
        Meal.self,
        Recipe.self,
        ShoppingListItem.self,
        TodoItem.self,
        TodoItemCategory.self,
        User.self,
    ])

    /// The on-disk location of the default (non-in-memory) store, resolved from the
    /// configuration instead of hardcoded. Used by local-data reset.
    static var defaultStoreURL: URL {
        ModelConfiguration(schema: schema).url
    }

    static func createModelContainer(isStoredInMemoryOnly: Bool) throws -> ModelContainer {
        let modelConfiguration = ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: isStoredInMemoryOnly)
        return try ModelContainer(for: schema, configurations: [modelConfiguration])
    }
}
