import Foundation
import SwiftData
import XCTest

@testable import Vesta

@MainActor
final class CascadeDeleteTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var currentUser: User!
    
    override func setUpWithError() throws {
        container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = container.mainContext
        currentUser = Fixtures.createUser()
        context.insert(currentUser)
        try context.save()
    }
    
    override func tearDownWithError() throws {
        container = nil
        context = nil
        currentUser = nil
    }
    
    // MARK: - Recipe Deletion Preserves Meals
    
    func testRecipeDeletionPreservesMealsWithCachedTitle() throws {
        // Create a recipe
        let recipe = Recipe(
            title: "Spaghetti Bolognese",
            details: "Delicious pasta dish",
            owner: currentUser
        )
        context.insert(recipe)
        
        // Create multiple meals for this recipe
        let meal1 = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: recipe,
            mealType: .dinner,
            owner: currentUser
        )
        let meal2 = Meal(
            scalingFactor: 2.0,
            todoItem: nil,
            recipe: recipe,
            mealType: .lunch,
            owner: currentUser
        )
        context.insert(meal1)
        context.insert(meal2)
        
        try context.save()
        
        // Verify initial state
        XCTAssertEqual(meal1.cachedRecipeTitle, "Spaghetti Bolognese")
        XCTAssertEqual(meal2.cachedRecipeTitle, "Spaghetti Bolognese")
        XCTAssertEqual(meal1.recipe, recipe)
        XCTAssertEqual(meal2.recipe, recipe)
        
        // Delete the recipe
        context.delete(recipe)
        try context.save()
        
        // Verify meals still exist but recipe is nil
        let mealsAfterDeletion = try context.fetch(FetchDescriptor<Meal>())
        XCTAssertEqual(mealsAfterDeletion.count, 2, "Meals should still exist after recipe deletion")
        
        // Verify cached title is preserved
        for meal in mealsAfterDeletion {
            XCTAssertNil(meal.recipe, "Recipe reference should be nil")
            XCTAssertEqual(meal.cachedRecipeTitle, "Spaghetti Bolognese", "Cached title should be preserved")
        }
    }
    
    func testRecipeDeletionDoesNotCascadeToMeals() throws {
        // Create a recipe
        let recipe = Recipe(
            title: "Test Recipe",
            details: "Test details",
            owner: currentUser
        )
        context.insert(recipe)
        
        // Create 5 meals for this recipe
        var meals: [Meal] = []
        for i in 0..<5 {
            let meal = Meal(
                scalingFactor: Double(i + 1),
                todoItem: nil,
                recipe: recipe,
                mealType: .dinner,
                owner: currentUser
            )
            context.insert(meal)
            meals.append(meal)
        }
        
        try context.save()
        
        // Verify all meals are linked to the recipe
        let allMealsBefore = try context.fetch(FetchDescriptor<Meal>())
        XCTAssertEqual(allMealsBefore.count, 5)
        
        // Delete the recipe
        context.delete(recipe)
        try context.save()
        
        // Verify all meals still exist
        let allMealsAfter = try context.fetch(FetchDescriptor<Meal>())
        XCTAssertEqual(allMealsAfter.count, 5, "All meals should still exist")
        
        // Verify all meals have nil recipe but cached title
        for meal in allMealsAfter {
            XCTAssertNil(meal.recipe)
            XCTAssertEqual(meal.cachedRecipeTitle, "Test Recipe")
        }
    }
    
    // MARK: - Cached Title Updates
    
    func testCachedTitleUpdatesWhenRecipeChanges() throws {
        let recipe1 = Recipe(
            title: "Original Recipe",
            details: "Original details",
            owner: currentUser
        )
        let recipe2 = Recipe(
            title: "New Recipe",
            details: "New details",
            owner: currentUser
        )
        context.insert(recipe1)
        context.insert(recipe2)
        
        let meal = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: recipe1,
            mealType: .dinner,
            owner: currentUser
        )
        context.insert(meal)
        
        try context.save()
        
        // Verify initial cached title
        XCTAssertEqual(meal.cachedRecipeTitle, "Original Recipe")
        
        // Change recipe using helper method
        meal.setRecipe(recipe2, currentUser: currentUser)
        try context.save()
        
        // Verify cached title updated
        XCTAssertEqual(meal.cachedRecipeTitle, "New Recipe")
        XCTAssertEqual(meal.recipe, recipe2)
    }
    
    func testCachedTitleSetToNilWhenRecipeSetToNil() throws {
        let recipe = Recipe(
            title: "Test Recipe",
            details: "Test details",
            owner: currentUser
        )
        context.insert(recipe)
        
        let meal = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: recipe,
            mealType: .dinner,
            owner: currentUser
        )
        context.insert(meal)
        
        try context.save()
        
        // Verify initial state
        XCTAssertEqual(meal.cachedRecipeTitle, "Test Recipe")
        
        // Set recipe to nil
        meal.setRecipe(nil, currentUser: currentUser)
        try context.save()
        
        // Verify cached title is nil
        XCTAssertNil(meal.cachedRecipeTitle)
        XCTAssertNil(meal.recipe)
    }
    
    // MARK: - Meal Display with Nil Recipe
    
    func testMealDisplayWithNilRecipeButCachedTitle() throws {
        let meal = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: nil,
            mealType: .dinner,
            owner: currentUser
        )
        meal.cachedRecipeTitle = "Orphaned Recipe"
        context.insert(meal)
        
        try context.save()
        
        // Verify meal exists with nil recipe but cached title
        let fetchedMeal = try context.fetch(FetchDescriptor<Meal>()).first
        XCTAssertNotNil(fetchedMeal)
        XCTAssertNil(fetchedMeal?.recipe)
        XCTAssertEqual(fetchedMeal?.cachedRecipeTitle, "Orphaned Recipe")
    }
    
    func testMealCreatedWithoutRecipeHasNilCachedTitle() throws {
        let meal = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: nil,
            mealType: .dinner,
            owner: currentUser
        )
        context.insert(meal)
        
        try context.save()
        
        // Verify cached title is nil when created without recipe
        XCTAssertNil(meal.cachedRecipeTitle)
        XCTAssertNil(meal.recipe)
    }
    
    // MARK: - Migration
    
    func testBackfillCachedRecipeTitles() throws {
        // Create a recipe
        let recipe = Recipe(
            title: "Backfill Test Recipe",
            details: "Test details",
            owner: currentUser
        )
        context.insert(recipe)
        
        // Create meals with nil cached title (simulating old data)
        let meal1 = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: recipe,
            mealType: .dinner,
            owner: currentUser
        )
        meal1.cachedRecipeTitle = nil  // Simulate old data
        context.insert(meal1)
        
        let meal2 = Meal(
            scalingFactor: 2.0,
            todoItem: nil,
            recipe: recipe,
            mealType: .lunch,
            owner: currentUser
        )
        meal2.cachedRecipeTitle = nil  // Simulate old data
        context.insert(meal2)
        
        try context.save()
        
        // Verify initial state
        XCTAssertNil(meal1.cachedRecipeTitle)
        XCTAssertNil(meal2.cachedRecipeTitle)
        
        // Run backfill
        MigrationManager.backfillCachedRecipeTitles(in: context)
        
        // Verify cached titles are now set
        XCTAssertEqual(meal1.cachedRecipeTitle, "Backfill Test Recipe")
        XCTAssertEqual(meal2.cachedRecipeTitle, "Backfill Test Recipe")
    }
    
    func testBackfillDoesNotOverwriteExistingCachedTitle() throws {
        let recipe = Recipe(
            title: "Current Recipe Title",
            details: "Test details",
            owner: currentUser
        )
        context.insert(recipe)
        
        let meal = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: recipe,
            mealType: .dinner,
            owner: currentUser
        )
        meal.cachedRecipeTitle = "Old Recipe Title"  // Different from current recipe title
        context.insert(meal)
        
        try context.save()
        
        // Run backfill
        MigrationManager.backfillCachedRecipeTitles(in: context)
        
        // Verify cached title was NOT overwritten (it already had a value)
        XCTAssertEqual(meal.cachedRecipeTitle, "Old Recipe Title")
    }
    
    // MARK: - Sync
    
    func testMealSyncPreservesCachedTitle() throws {
        let meal = Meal(
            scalingFactor: 1.5,
            todoItem: nil,
            recipe: nil,
            mealType: .lunch,
            owner: currentUser
        )
        meal.cachedRecipeTitle = "Sync Test Meal"
        context.insert(meal)
        
        try context.save()
        
        // Convert to DTO
        let dto = meal.toDTO()
        
        // Verify cached title is in DTO
        XCTAssertEqual(dto["cachedRecipeTitle"] as? String, "Sync Test Meal")
        
        // Create new meal and update from DTO
        let restoredMeal = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: nil,
            mealType: .dinner,
            owner: currentUser
        )
        context.insert(restoredMeal)
        restoredMeal.update(from: dto)
        
        try context.save()
        
        // Verify cached title was restored
        XCTAssertEqual(restoredMeal.cachedRecipeTitle, "Sync Test Meal")
        XCTAssertEqual(restoredMeal.scalingFactor, 1.5)
        XCTAssertEqual(restoredMeal.mealType, .lunch)
    }
    
    func testMealSyncHandlesNilCachedTitle() throws {
        let meal = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: nil,
            mealType: .dinner,
            owner: currentUser
        )
        meal.cachedRecipeTitle = nil
        context.insert(meal)
        
        try context.save()
        
        // Convert to DTO
        let dto = meal.toDTO()
        
        // Verify cached title key exists in DTO
        XCTAssertTrue(dto.keys.contains("cachedRecipeTitle"))
        
        // Create new meal with "Old Value"
        let restoredMeal = Meal(
            scalingFactor: 1.0,
            todoItem: nil,
            recipe: nil,
            mealType: .dinner,
            owner: currentUser
        )
        restoredMeal.cachedRecipeTitle = "Old Value"
        context.insert(restoredMeal)
        
        try context.save()
        
        // Update from DTO - this should set cachedRecipeTitle to nil
        restoredMeal.update(from: dto)
        
        try context.save()
        
        // Verify cached title was set to nil
        XCTAssertNil(restoredMeal.cachedRecipeTitle)
    }
}
