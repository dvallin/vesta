import Foundation
import SwiftData

extension Recipe {
    /// Converts the Recipe entity to a DTO (Data Transfer Object) for API syncing
    func toDTO() -> [String: Any] {
        var dto: [String: Any] = [
            "entityType": "Recipe",
            "localRevision": localRevision,
            "uid": uid,
            "ownerId": owner?.uid ?? "",
            "isShared": isShared,

            "title": title,
            "details": details,
            "createdAt": createdAt,
            "deletedAt": deletedAt as Any,
            "expireAt": expireAt as Any,
        ]

        dto["seasonality"] = seasonality?.rawValue as Any

        // Add meal types
        dto["mealTypes"] = mealTypes.map { $0.rawValue }

        // Add tags
        dto["tags"] = tags

        // Add new fields
        dto["servings"] = servings
        dto["isFavorite"] = isFavorite
        dto["difficulty"] = difficulty?.rawValue as Any
        dto["sourceURL"] = sourceURL as Any
        dto["notes"] = notes

        dto["ingredients"] = ingredients.map { $0.toDTO() }
        dto["steps"] = steps.map { $0.toDTO() }
        dto["mealIds"] = meals.compactMap { $0.uid }

        return dto
    }

    /// Updates the entity's properties from a dictionary of values
    func update(from data: [String: Any]) {
        if data.keys.contains("deletedAt") {
            self.deletedAt = data["deletedAt"] as? Date
        }
        if data.keys.contains("expireAt") {
            self.expireAt = data["expireAt"] as? Date
        }
        if let createdAt = data["createdAt"] as? Date {
            self.createdAt = createdAt
        }
        if let isShared = data["isShared"] as? Bool {
            self.isShared = isShared
        }

        if let title = data["title"] as? String {
            self.title = title
        }

        if let details = data["details"] as? String {
            self.details = details
        }

        if data.keys.contains("seasonality") {
            if let seasonalityRaw = data["seasonality"] as? String {
                self.seasonality = Seasonality(rawValue: seasonalityRaw)
            } else {
                self.seasonality = nil
            }
        }

        if data.keys.contains("mealTypes") {
            self.mealTypes =
                (data["mealTypes"] as? [String])?.compactMap { MealType(rawValue: $0) } ?? []
        }

        if data.keys.contains("tags") {
            self.tags = data["tags"] as? [String] ?? []
        }

        if let servings = data["servings"] as? Int {
            self.servings = servings
        }
        if let isFavorite = data["isFavorite"] as? Bool {
            self.isFavorite = isFavorite
        }
        if data.keys.contains("difficulty") {
            if let difficultyRaw = data["difficulty"] as? String {
                self.difficulty = Difficulty(rawValue: difficultyRaw)
            } else {
                self.difficulty = nil
            }
        }
        if data.keys.contains("sourceURL") {
            self.sourceURL = data["sourceURL"] as? String
        }
        if let notes = data["notes"] as? String {
            self.notes = notes
        }

        // Process ingredients from data (absent key preserves existing children)
        if data.keys.contains("ingredients") {
            self.ingredients.removeAll()
            if let ingredients = data["ingredients"] as? [[String: Any]] {
                for ingredientData in ingredients {
                    if let ingredient = Ingredient.fromDTO(ingredientData, recipe: self) {
                        self.ingredients.append(ingredient)
                    }
                }
            }
        }

        // Process steps from data (absent key preserves existing children)
        if data.keys.contains("steps") {
            self.steps.removeAll()
            if let steps = data["steps"] as? [[String: Any]] {
                for stepData in steps {
                    if let step = RecipeStep.fromDTO(stepData, recipe: self) {
                        self.steps.append(step)
                    }
                }
            }
        }
    }
}

extension Ingredient {
    /// Converts the Ingredient entity to a DTO (Data Transfer Object) for API syncing
    func toDTO() -> [String: Any] {
        var dto: [String: Any] = [
            "entityType": "Ingredient",

            "name": name,
            "order": order,
        ]

        // Add optional properties (always include to ensure nil values are synced)
        dto["quantity"] = quantity as Any
        dto["unit"] = unit?.rawValue as Any
        dto["group"] = group as Any

        return dto
    }

    /// Creates an Ingredient instance from a DTO (Data Transfer Object)
    /// - Parameters:
    ///   - data: Dictionary containing ingredient data
    ///   - recipe: The recipe to associate this ingredient with
    /// - Returns: A new Ingredient instance, or nil if required data is missing
    static func fromDTO(_ data: [String: Any], recipe: Recipe?) -> Ingredient? {
        guard let name = data["name"] as? String,
            let order = data["order"] as? Int
        else { return nil }

        let quantity = data["quantity"] as? Double
        var unit: Unit? = nil
        if let unitRaw = data["unit"] as? String {
            unit = Unit(rawValue: unitRaw)
        }

        let group = data["group"] as? String

        return Ingredient(
            name: name,
            order: order,
            quantity: quantity,
            unit: unit,
            group: group,
            recipe: recipe
        )
    }
}

extension RecipeStep {
    /// Converts the RecipeStep entity to a DTO (Data Transfer Object) for API syncing
    func toDTO() -> [String: Any] {
        var dto: [String: Any] = [
            "entityType": "RecipeStep",

            "order": order,
            "instruction": instruction,
            "type": type.rawValue,
        ]

        // Add optional duration (always include to ensure nil values are synced)
        dto["duration"] = duration as Any

        return dto
    }

    /// Creates a RecipeStep instance from a DTO (Data Transfer Object)
    /// - Parameters:
    ///   - data: Dictionary containing recipe step data
    ///   - recipe: The recipe to associate this step with
    /// - Returns: A new RecipeStep instance, or nil if required data is missing
    static func fromDTO(_ data: [String: Any], recipe: Recipe?) -> RecipeStep? {
        guard let order = data["order"] as? Int,
            let instruction = data["instruction"] as? String,
            let typeRaw = data["type"] as? String,
            let type = StepType(rawValue: typeRaw)
        else { return nil }

        let duration = data["duration"] as? TimeInterval

        return RecipeStep(
            order: order,
            instruction: instruction,
            type: type,
            duration: duration,
            recipe: recipe
        )
    }
}
