import FirebaseCore
import Foundation
import OSLog
import SwiftData
import XCTest

@testable import Vesta

/// Tests how a document that left a snapshot's result set is resolved locally (bug 3).
///
/// `.removed` snapshot changes used to be skipped outright with a comment claiming they
/// were "handled elsewhere". They are not. Firestore reports `.removed` both when a
/// document is deleted and when it stops matching the query — and the friend queries are
/// filtered on `isShared == true`. So when a friend unshares an entity, it leaves their
/// query, arrives as `.removed`, was skipped, and the stale copy stayed on the device
/// forever with no error anywhere.
///
/// The rule under test: a removal we cannot attribute to our own trash lifecycle means we
/// must not keep showing that entity.
final class SyncRemovalResolutionTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    @MainActor
    override func setUpWithError() throws {
        container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = container.mainContext
    }

    override func tearDown() {
        context = nil
        container = nil
    }

    // MARK: - Resolution rule

    func testRemovalOfAnEntityOwnedBySomeoneElseMeansItMustNotStayVisible() {
        XCTAssertTrue(
            SyncRemovalRule.foreignEntityMustBeDropped,
            "A friend's unshare or delete reaches us as a removal; keeping the local copy "
                + "is what leaves a ghost entity on the device forever."
        )
    }

    func testRemovalOfAnEntityWeOwnIsNotActioned() {
        // Our own entities only leave the query because they were hard-deleted, which is
        // CleanupService's 30-day trash contract to perform, not the listener's.
        XCTAssertTrue(
            SyncRemovalRule.isOwnTrashLifecycle,
            "Our own removals are handled by the TTL/trash path, not by the apply path."
        )
    }

    // MARK: - Applying a removal

    @MainActor
    func testApplyingAFriendsRemovalDeletesTheLocalCopy() throws {
        let me = Fixtures.user(uid: "me")
        let friend = Fixtures.user(uid: "friend")
        context.insert(me)
        context.insert(friend)

        let todo = Fixtures.todoItem(title: "shared", details: "d", owner: friend)
        context.insert(todo)
        try context.save()

        let removal = SyncRemoval(entityType: "TodoItem", uid: todo.uid)
        let resolver = SyncRemovalResolver(modelContext: context)
        let resolution = resolver.resolve(removal, currentUser: me)
        try resolver.commit()

        XCTAssertEqual(resolution, SyncRemovalAction.deleteLocalCopy)
        XCTAssertNil(
            try context.fetch(FetchDescriptor<TodoItem>()).first { $0.uid == todo.uid },
            "A friend's unshare must remove the entity from this device."
        )
    }

    @MainActor
    func testApplyingARemovalForAnEntityWeOwnLeavesItAlone() throws {
        let me = Fixtures.user(uid: "me")
        context.insert(me)
        let todo = Fixtures.todoItem(title: "mine", details: "d", owner: me)
        context.insert(todo)
        try context.save()

        let removal = SyncRemoval(entityType: "TodoItem", uid: todo.uid)
        let resolution = SyncRemovalResolver(modelContext: context).resolve(removal, currentUser: me)

        XCTAssertEqual(
            resolution, SyncRemovalAction.leaveInPlace,
            "Our own soft-delete/expiry lifecycle is the trash bin's job; the listener must "
                + "not delete a row the user can still restore."
        )
        XCTAssertNotNil(try context.fetch(FetchDescriptor<TodoItem>()).first { $0.uid == todo.uid })
    }

    @MainActor
    func testRemovalOfSomethingWeNeverHadIsANoOp() {
        let me = Fixtures.user(uid: "me")
        context.insert(me)

        let resolution = SyncRemovalResolver(modelContext: context)
            .resolve(SyncRemoval(entityType: "TodoItem", uid: "never-seen"), currentUser: me)

        XCTAssertEqual(resolution, SyncRemovalAction.unknownEntity)
    }

    @MainActor
    func testRemovalOfAFriendsEntityResolvesForEverySyncedEntityType() throws {
        let me = Fixtures.user(uid: "me")
        let friend = Fixtures.user(uid: "friend")
        context.insert(me)
        context.insert(friend)

        let recipe = Fixtures.bolognese(owner: friend)
        let meal = Fixtures.meal(owner: friend)
        let item = Fixtures.shoppingListItem(name: "milk", owner: friend)
        context.insert(recipe)
        context.insert(meal)
        context.insert(item)
        try context.save()

        let resolver = SyncRemovalResolver(modelContext: context)
        for removal in [
            SyncRemoval(entityType: "Recipe", uid: recipe.uid),
            SyncRemoval(entityType: "Meal", uid: meal.uid),
            SyncRemoval(entityType: "ShoppingListItem", uid: item.uid),
        ] {
            XCTAssertEqual(
                resolver.resolve(removal, currentUser: me), SyncRemovalAction.deleteLocalCopy,
                "\(removal.entityType) removals must be handled, not skipped."
            )
        }
        try resolver.commit()

        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Meal>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingListItem>()).count, 0)
    }

    @MainActor
    func testRemovalOfAFriendsUserDoesNotDeleteOtherPeoplesData() async throws {
        let me = Fixtures.user(uid: "me")
        let friend = Fixtures.user(uid: "friend")
        let todo = Fixtures.todoItem(title: "theirs", details: "d", owner: friend)
        context.insert(me)
        context.insert(friend)
        context.insert(todo)
        try context.save()

        // A friend leaving removes the friend record. Their entities were removed by
        // their own removals; anything still here belongs to us or to another friend.
        let resolver = SyncRemovalResolver(modelContext: context)
        resolver.resolve(SyncRemoval(entityType: "User", uid: friend.uid), currentUser: me)

        XCTAssertEqual(
            try context.fetch(FetchDescriptor<User>()).count, 2,
            "User removals are handled by the account-deletion path, not by entity removal."
        )
    }

    // MARK: - End to end through the real-time subscription

    /// The path that was broken in production: a removal reported for a friend's entity
    /// has to remove it from this device.
    ///
    /// This drives the service's removal step directly rather than going through
    /// `startSync`, which would couple the assertion to the initial-pull delay and to a
    /// real FirebaseAuth session.
    @MainActor
    func testSyncServiceAppliesAFriendsRemovalToTheLocalStore() throws {
        let me = Fixtures.user(uid: "me")
        let friend = Fixtures.user(uid: "friend")
        let todo = Fixtures.todoItem(title: "shared", details: "d", owner: friend)
        context.insert(me)
        context.insert(friend)
        context.insert(todo)
        try context.save()

        let stub = StubSyncAPIClient()
        let coordinator = EntityProcessorCoordinator(
            modelContext: context,
            users: UserService(modelContext: context),
            todoItems: TodoItemService(modelContext: context),
            todoItemCategories: TodoItemCategoryService(modelContext: context),
            meals: MealService(modelContext: context),
            recipes: RecipeService(modelContext: context),
            shoppingItems: ShoppingListItemService(modelContext: context),
            logger: Logger(subsystem: "t", category: "t"))

        // `UserAuthService` registers a real FirebaseAuth listener in its initializer, so
        // Firebase has to be configured before it can be constructed.
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
        let auth = UserAuthService(modelContext: context)
        auth.setCurrentUser(user: me)

        let service = SyncService(
            apiClient: stub, auth: auth,
            entityProcessors: coordinator, modelContext: context)

        service.applyRemovals([
            SyncRemoval(
                entityType: "TodoItem", uid: todo.uid,
                scope: .friendSharedEntities(friendId: friend.uid))
        ])

        XCTAssertEqual(
            try context.fetch(FetchDescriptor<TodoItem>()).first { $0.uid == todo.uid }, nil,
            "A friend unsharing an entity must remove it from this device. Before the fix "
                + "the listener dropped `.removed` and the copy stayed forever."
        )
    }

    // MARK: - Re-sharing round trip

    @MainActor
    func testARemovedEntityCanComeBackWhenReShared() async throws {
        let me = Fixtures.user(uid: "me")
        let friend = Fixtures.user(uid: "friend")
        context.insert(me)
        context.insert(friend)
        let resolver = SyncRemovalResolver(modelContext: context)

        // First push of the shared entity arrives.
        let dto: [String: Any] = [
            "entityType": "TodoItem",
            "uid": "shared-1",
            "ownerId": friend.uid,
            "title": "shared task",
            "details": "d",
        ]
        let processor = TodoItemEntityProcessor(
            modelContext: context, logger: Logger(subsystem: "t", category: "t"),
            todoItems: TodoItemService(modelContext: context),
            users: UserService(modelContext: context),
            meals: MealService(modelContext: context),
            shoppingItems: ShoppingListItemService(modelContext: context),
            todoItemCategories: TodoItemCategoryService(modelContext: context))
        try await applyProcessor(processor, dto)

        // The friend unshares it.
        resolver.resolve(SyncRemoval(entityType: "TodoItem", uid: "shared-1"), currentUser: me)
        try resolver.commit()
        XCTAssertEqual(try context.fetch(FetchDescriptor<TodoItem>()).first { $0.uid == "shared-1" }, nil)

        // The friend shares it again.
        try await applyProcessor(processor, dto)
        let back = try context.fetch(FetchDescriptor<TodoItem>()).first { $0.uid == "shared-1" }
        XCTAssertNotNil(back, "Re-sharing must round-trip: the document is simply applied again.")
    }

    @MainActor
    private func applyProcessor(
        _ processor: TodoItemEntityProcessor, _ dto: [String: Any]
    ) async throws {
        try await processor.process(entities: [dto])
    }
}