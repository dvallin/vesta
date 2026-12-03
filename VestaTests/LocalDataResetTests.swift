import SwiftData
import XCTest

@testable import Vesta

final class LocalDataResetTests: XCTestCase {
    var tempDirectory: URL!
    var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appending(path: "LocalDataResetTests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(
            at: tempDirectory, withIntermediateDirectories: true)
        suiteName = "LocalDataResetTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        defaults.removePersistentDomain(forName: suiteName)
        tempDirectory = nil
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func storeURL(named name: String = "default.store") -> URL {
        tempDirectory.appending(path: name)
    }

    private func createFile(_ url: URL, contents: String = "data") {
        FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: Data(contents.utf8))
    }

    // MARK: - Store file deletion

    func testDeletesStoreAndSidecarFiles() throws {
        let store = storeURL()
        createFile(store)
        createFile(storeURL(named: "default.store-wal"))
        createFile(storeURL(named: "default.store-shm"))
        let unrelated = storeURL(named: "unrelated.txt")
        createFile(unrelated)

        try LocalDataReset.resetLocalStore(storeURL: store, defaults: defaults)

        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path(percentEncoded: false)))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: storeURL(named: "default.store-wal").path(percentEncoded: false)))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: storeURL(named: "default.store-shm").path(percentEncoded: false)))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: unrelated.path(percentEncoded: false)),
            "Unrelated files must not be touched")
    }

    func testToleratesMissingStoreFiles() throws {
        // Nothing on disk — reset must not throw
        try LocalDataReset.resetLocalStore(storeURL: storeURL(), defaults: defaults)
    }

    func testDeletesOnlyExistingSidecars() throws {
        let store = storeURL()
        createFile(store)  // no -wal/-shm

        try LocalDataReset.resetLocalStore(storeURL: store, defaults: defaults)

        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path(percentEncoded: false)))
    }

    // MARK: - Sync timestamp reset

    func testRemovesLastSyncKeysOnly() throws {
        defaults.set(Date().timeIntervalSince1970, forKey: "lastSync_user-a")
        defaults.set(Date().timeIntervalSince1970, forKey: "lastSync_user-b")
        defaults.set("keep me", forKey: "someOtherSetting")

        try LocalDataReset.resetLocalStore(storeURL: storeURL(), defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "lastSync_user-a"))
        XCTAssertNil(defaults.object(forKey: "lastSync_user-b"))
        XCTAssertEqual(
            defaults.string(forKey: "someOtherSetting"), "keep me",
            "Unrelated defaults must be preserved")
    }

    func testFullResetClearsStoreAndSyncState() throws {
        let store = storeURL()
        createFile(store)
        createFile(storeURL(named: "default.store-wal"))
        defaults.set(Date().timeIntervalSince1970, forKey: "lastSync_user-a")

        try LocalDataReset.resetLocalStore(storeURL: store, defaults: defaults)

        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path(percentEncoded: false)))
        XCTAssertNil(defaults.object(forKey: "lastSync_user-a"))
    }

    // MARK: - In-Memory Store Wipe (Sign-Out & Account Deletion)

    @MainActor
    func testWipeInMemoryStoreDeletesAllModelsAndResetsSyncTimestamps() throws {
        let container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext

        let user = Fixtures.createUser()
        context.insert(user)

        let invite = Invite(
            uid: UUID().uuidString,
            createdAt: Date(),
            senderUid: user.uid,
            recipientUid: "other-uid"
        )
        invite.owner = user
        user.sentInvites = [invite]
        context.insert(invite)

        let category = TodoItemCategory(name: "Home", color: "#FF0000")
        context.insert(category)

        let todo = Fixtures.todayTodoItem(title: "Task", details: "Details", owner: user)
        todo.category = category
        context.insert(todo)

        let recipe = Fixtures.bolognese(owner: user)
        context.insert(recipe)

        let meal = Meal(
            scalingFactor: 1.0, todoItem: todo, recipe: recipe, mealType: .dinner, owner: user)
        context.insert(meal)

        let shoppingItem = ShoppingListItem(name: "Milk", todoItem: nil, owner: user)
        context.insert(shoppingItem)

        try context.save()

        defaults.set(Date().timeIntervalSince1970, forKey: "lastSync_user-a")
        defaults.set("preserve", forKey: "unrelatedKey")

        try LocalDataReset.wipeInMemoryStore(
            modelContext: context,
            defaults: defaults,
            clearAPIKey: false
        )

        XCTAssertEqual(try context.fetch(FetchDescriptor<TodoItem>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Meal>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingListItem>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TodoItemCategory>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Invite>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<User>()).count, 0)

        XCTAssertNil(defaults.object(forKey: "lastSync_user-a"))
        XCTAssertEqual(defaults.string(forKey: "unrelatedKey"), "preserve")
    }
}
