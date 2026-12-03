import SwiftData
import XCTest

@testable import Vesta

/// Locks the sync round-trip convention: `toDTO()` → `update(from:)` must
/// restore all scalar fields and embedded children, with **absent key →
/// preserve local value, explicit null → clear** semantics for optionals.
/// Relationship-ID keys are processor territory and intentionally not covered.
@MainActor
final class DTOSymmetryTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var owner: User!

    override func setUp() {
        super.setUp()
        container = try! ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = container.mainContext
        owner = Fixtures.createUser()
        context.insert(owner)
        try! context.save()
    }

    override func tearDown() {
        container = nil
        context = nil
        owner = nil
        super.tearDown()
    }

    // MARK: - Scalar round-trips

    func testTodoItemRoundTrip() throws {
        let dueDate = Date().addingTimeInterval(3600)
        let source = TodoItem.create(
            title: "Task", details: "Details", dueDate: dueDate,
            rescheduleDate: dueDate.addingTimeInterval(600),
            recurrenceFrequency: .weekly, recurrenceType: .fixed,
            repeatOn: [.monday, .friday], recurrenceInterval: 2,
            ignoreTimeComponent: false, priority: 1, owner: owner)
        source.isCompleted = true
        source.isShared = true
        let event = TodoEvent(
            eventType: .skipped, completedAt: Date().addingTimeInterval(-600),
            todoItem: source, previousDueDate: dueDate, previousRescheduleDate: nil)
        source.events.append(event)
        context.insert(source)
        try context.save()

        let target = TodoItem.create(title: "x", details: "y", owner: owner)
        context.insert(target)
        target.update(from: source.toDTO())

        XCTAssertEqual(target.title, source.title)
        XCTAssertEqual(target.details, source.details)
        XCTAssertEqual(target.isCompleted, source.isCompleted)
        XCTAssertEqual(target.ignoreTimeComponent, source.ignoreTimeComponent)
        XCTAssertEqual(target.priority, source.priority)
        XCTAssertEqual(target.dueDate, source.dueDate)
        XCTAssertEqual(target.rescheduleDate, source.rescheduleDate)
        XCTAssertEqual(target.recurrenceFrequency, source.recurrenceFrequency)
        XCTAssertEqual(target.recurrenceType, source.recurrenceType)
        XCTAssertEqual(target.recurrenceInterval, source.recurrenceInterval)
        XCTAssertEqual(target.repeatOn, source.repeatOn)
        XCTAssertEqual(target.deletedAt, source.deletedAt)
        XCTAssertEqual(target.expireAt, source.expireAt)
        XCTAssertEqual(target.isShared, source.isShared)
        XCTAssertEqual(target.events.count, 1)
        XCTAssertEqual(target.events.first?.eventType, .skipped)
        XCTAssertEqual(target.events.first?.completedAt, event.completedAt)
        XCTAssertEqual(target.events.first?.previousDueDate, dueDate)
        XCTAssertNil(target.events.first?.previousRescheduleDate)
    }

    func testRecipeRoundTrip() throws {
        let source = Fixtures.bolognese(owner: owner)
        source.setServings(4, currentUser: owner)
        source.setDifficulty(.medium, currentUser: owner)
        source.setSourceURL("https://example.com/recipe", currentUser: owner)
        source.setNotes("Family favorite", currentUser: owner)
        source.isShared = true
        context.insert(source)
        try context.save()

        let target = Recipe(title: "x", details: "y", ingredients: [], steps: [], owner: owner)
        context.insert(target)
        target.update(from: source.toDTO())

        XCTAssertEqual(target.title, source.title)
        XCTAssertEqual(target.details, source.details)
        XCTAssertEqual(target.seasonality, source.seasonality)
        XCTAssertEqual(target.mealTypes, source.mealTypes)
        XCTAssertEqual(target.tags, source.tags)
        XCTAssertEqual(target.servings, source.servings)
        XCTAssertEqual(target.isFavorite, source.isFavorite)
        XCTAssertEqual(target.difficulty, source.difficulty)
        XCTAssertEqual(target.sourceURL, source.sourceURL)
        XCTAssertEqual(target.notes, source.notes)
        XCTAssertEqual(target.isShared, source.isShared)

        XCTAssertEqual(target.ingredients.count, source.ingredients.count)
        for (restored, original) in zip(
            target.ingredients.sorted { $0.order < $1.order },
            source.ingredients.sorted { $0.order < $1.order })
        {
            XCTAssertEqual(restored.name, original.name)
            XCTAssertEqual(restored.order, original.order)
            XCTAssertEqual(restored.quantity, original.quantity)
            XCTAssertEqual(restored.unit, original.unit)
            XCTAssertEqual(restored.group, original.group)
        }

        XCTAssertEqual(target.steps.count, source.steps.count)
        for (restored, original) in zip(
            target.steps.sorted { $0.order < $1.order },
            source.steps.sorted { $0.order < $1.order })
        {
            XCTAssertEqual(restored.instruction, original.instruction)
            XCTAssertEqual(restored.order, original.order)
            XCTAssertEqual(restored.type, original.type)
            XCTAssertEqual(restored.duration, original.duration)
        }
    }

    func testMealRoundTrip() throws {
        let source = Meal(scalingFactor: 2.5, todoItem: nil, recipe: nil, mealType: .lunch, owner: owner)
        source.isShared = true
        context.insert(source)
        try context.save()

        let target = Meal(scalingFactor: 1.0, todoItem: nil, recipe: nil, mealType: .dinner, owner: owner)
        context.insert(target)
        target.update(from: source.toDTO())

        XCTAssertEqual(target.scalingFactor, source.scalingFactor)
        XCTAssertEqual(target.mealType, source.mealType)
        XCTAssertEqual(target.isShared, source.isShared)
    }

    func testShoppingListItemRoundTrip() throws {
        let source = ShoppingListItem(
            name: "Milk", quantity: 1.5, unit: .liter, todoItem: nil, owner: owner)
        source.isShared = true
        context.insert(source)
        try context.save()

        let target = ShoppingListItem(name: "x", todoItem: nil, owner: owner)
        context.insert(target)
        target.update(from: source.toDTO())

        XCTAssertEqual(target.name, source.name)
        XCTAssertEqual(target.quantity, source.quantity)
        XCTAssertEqual(target.unit, source.unit)
        XCTAssertEqual(target.isShared, source.isShared)
    }

    func testUserRoundTrip() throws {
        let source = Fixtures.createUser()
        source.uid = "source-user"  // distinct from owner (uid is @Attribute(.unique))
        source.isOnHoliday = true
        source.holidayStartDate = Date().addingTimeInterval(-86400)
        source.isShared = true
        source.shareMeals = true
        source.shareShoppingItems = true
        let invite = Invite(
            uid: "inv-1", createdAt: Date(), senderUid: "sender-1", recipientUid: source.uid,
            senderEmail: "sender@example.com", recipientEmail: source.email)
        source.receivedInvites.append(invite)
        context.insert(source)
        try context.save()

        let target = User(uid: "other-user")
        context.insert(target)
        target.update(from: source.toDTO())

        XCTAssertEqual(target.email, source.email)
        XCTAssertEqual(target.displayName, source.displayName)
        XCTAssertEqual(target.photoURL, source.photoURL)
        XCTAssertEqual(target.isEmailVerified, source.isEmailVerified)
        XCTAssertEqual(target.createdAt, source.createdAt)
        XCTAssertEqual(target.lastSignInAt, source.lastSignInAt)
        XCTAssertEqual(target.isOnHoliday, source.isOnHoliday)
        XCTAssertEqual(target.holidayStartDate, source.holidayStartDate)
        XCTAssertEqual(target.isShared, source.isShared)
        XCTAssertEqual(target.shareMeals, true)
        XCTAssertEqual(target.shareShoppingItems, true)
        XCTAssertEqual(target.receivedInvites.count, 1)
        XCTAssertEqual(target.receivedInvites.first?.uid, "inv-1")
        XCTAssertEqual(target.receivedInvites.first?.senderEmail, "sender@example.com")
    }

    // MARK: - Absent key preserves, explicit null clears

    func testAbsentIsSharedPreservesLocalValue() throws {
        // Every entity migrated to the preserve-on-absent pattern
        let todoItem = TodoItem.create(title: "t", details: "", owner: owner)
        let recipe = Fixtures.bolognese(owner: owner)
        let meal = Meal(
            scalingFactor: 1, todoItem: nil, recipe: nil, mealType: .dinner, owner: owner)
        let shoppingItem = ShoppingListItem(name: "s", todoItem: nil, owner: owner)
        let user = Fixtures.createUser()
        user.uid = "shared-user"  // distinct from owner (uid is @Attribute(.unique))
        try context.save()

        var todoDTO = todoItem.toDTO()
        todoDTO.removeValue(forKey: "isShared")
        todoItem.isShared = true
        todoItem.update(from: todoDTO)
        XCTAssertTrue(todoItem.isShared, "TodoItem.isShared must survive a DTO without the key")

        var recipeDTO = recipe.toDTO()
        recipeDTO.removeValue(forKey: "isShared")
        recipe.isShared = true
        recipe.update(from: recipeDTO)
        XCTAssertTrue(recipe.isShared, "Recipe.isShared must survive a DTO without the key")

        var mealDTO = meal.toDTO()
        mealDTO.removeValue(forKey: "isShared")
        meal.isShared = true
        meal.update(from: mealDTO)
        XCTAssertTrue(meal.isShared, "Meal.isShared must survive a DTO without the key")

        var itemDTO = shoppingItem.toDTO()
        itemDTO.removeValue(forKey: "isShared")
        shoppingItem.isShared = true
        shoppingItem.update(from: itemDTO)
        XCTAssertTrue(
            shoppingItem.isShared, "ShoppingListItem.isShared must survive a DTO without the key")

        var userDTO = user.toDTO()
        userDTO.removeValue(forKey: "isShared")
        user.isShared = true
        user.update(from: userDTO)
        XCTAssertTrue(user.isShared, "User.isShared must survive a DTO without the key")
    }

    func testAbsentOptionalKeyPreservesLocalValue() throws {
        let item = TodoItem.create(
            title: "t", details: "", dueDate: Date(), owner: owner)
        try context.save()

        var dto = item.toDTO()
        dto.removeValue(forKey: "dueDate")
        item.update(from: dto)
        XCTAssertNotNil(item.dueDate, "absent dueDate key must preserve the local value")
    }

    func testExplicitNullClearsOptionalValue() throws {
        let item = TodoItem.create(
            title: "t", details: "", dueDate: Date(), owner: owner)
        try context.save()

        var dto = item.toDTO()
        dto["dueDate"] = NSNull()
        item.update(from: dto)
        XCTAssertNil(item.dueDate, "explicit null must clear the local value")
    }

    // MARK: - Children key-gating

    func testAbsentIngredientsKeyPreservesRecipeChildren() throws {
        let recipe = Fixtures.bolognese(owner: owner)
        context.insert(recipe)
        try context.save()

        var dto = recipe.toDTO()
        dto.removeValue(forKey: "ingredients")
        dto.removeValue(forKey: "steps")
        recipe.update(from: dto)

        XCTAssertFalse(recipe.ingredients.isEmpty, "absent ingredients key must preserve children")
        XCTAssertFalse(recipe.steps.isEmpty, "absent steps key must preserve children")
    }

    func testPresentEmptyChildrenClearRecipeChildren() throws {
        let recipe = Fixtures.bolognese(owner: owner)
        context.insert(recipe)
        try context.save()

        var dto = recipe.toDTO()
        dto["ingredients"] = [[String: Any]]()
        dto["steps"] = [[String: Any]]()
        recipe.update(from: dto)

        XCTAssertTrue(recipe.ingredients.isEmpty)
        XCTAssertTrue(recipe.steps.isEmpty)
    }

    func testAbsentInvitesKeyPreservesUserInvites() throws {
        let user = Fixtures.createUser()
        user.uid = "invited-user"  // distinct from owner (uid is @Attribute(.unique))
        let invite = Invite(
            uid: "inv-1", createdAt: Date(), senderUid: "s", recipientUid: user.uid)
        user.receivedInvites.append(invite)
        context.insert(user)
        try context.save()

        var dto = user.toDTO()
        dto.removeValue(forKey: "receivedInvites")
        dto.removeValue(forKey: "sentInvites")
        user.update(from: dto)

        XCTAssertEqual(user.receivedInvites.count, 1, "absent invite keys must preserve invites")
    }

    // MARK: - TodoEvent strict parsing

    func testTodoEventFromDTORejectsFabrication() throws {
        let item = TodoItem.create(title: "t", details: "", owner: owner)
        context.insert(item)
        try context.save()

        var dto = item.toDTO()
        dto["events"] = [
            // unknown event type → skipped (was: defaulted to .completed)
            ["eventType": "bogus", "completedAt": Date()],
            // missing completedAt → skipped (was: fabricated as Date())
            ["eventType": "completed"],
            // valid event survives
            ["eventType": "completed", "completedAt": Date(timeIntervalSince1970: 1_700_000_000)],
        ]
        item.update(from: dto)

        XCTAssertEqual(item.events.count, 1)
        XCTAssertEqual(
            item.events.first?.completedAt, Date(timeIntervalSince1970: 1_700_000_000))
    }
}
