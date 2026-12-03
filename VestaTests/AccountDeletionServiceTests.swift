import SwiftData
import XCTest

@testable import Vesta

@MainActor
final class AccountDeletionServiceTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var recorder: CallRecorder!
    private var apiClient: MockAccountDeletionAPIClient!
    private var authProvider: MockAccountAuthProvider!

    override func setUp() {
        super.setUp()
        container = try! ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = container.mainContext
        suiteName = "AccountDeletionServiceTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        recorder = CallRecorder()
        apiClient = MockAccountDeletionAPIClient(recorder: recorder)
        authProvider = MockAccountAuthProvider(recorder: recorder)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        container = nil
        context = nil
        defaults = nil
        suiteName = nil
        recorder = nil
        apiClient = nil
        authProvider = nil
        super.tearDown()
    }

    // MARK: - Mocks

    private final class CallRecorder {
        var calls: [String] = []
        func record(_ call: String) { calls.append(call) }
    }

    private final class MockAccountDeletionAPIClient: AccountDeletionAPIClient {
        let recorder: CallRecorder
        var error: Error?
        private(set) var deletedUIDs: [String] = []

        init(recorder: CallRecorder) { self.recorder = recorder }

        func deleteAllUserData(uid: String) async throws {
            recorder.record("remote")
            deletedUIDs.append(uid)
            if let error { throw error }
        }
    }

    private final class MockAccountAuthProvider: AccountAuthProviding {
        let recorder: CallRecorder
        var currentUID: String? = "test-uid"
        var reauthError: Error?
        var deleteError: Error?

        init(recorder: CallRecorder) { self.recorder = recorder }

        func reauthenticate(password: String) async throws {
            recorder.record("reauth")
            if let reauthError { throw reauthError }
        }

        func deleteCurrentUser() async throws {
            recorder.record("authDelete")
            if let deleteError { throw deleteError }
        }
    }

    // MARK: - Helpers

    private func makeService() -> AccountDeletionService {
        AccountDeletionService(
            modelContext: context,
            apiClient: apiClient,
            authProvider: authProvider,
            defaults: defaults
        )
    }

    /// Seeds a realistic object graph touching every top-level model type.
    private func seedLocalData() throws {
        let user = Fixtures.createUser()
        context.insert(user)

        let category = TodoItemCategory(name: "Home", color: "#FF0000")
        context.insert(category)

        let todo = Fixtures.todayTodoItem(title: "Task", details: "Details", owner: user)
        todo.category = category
        context.insert(todo)

        let recipe = Fixtures.bolognese(owner: user)
        context.insert(recipe)

        let shoppingItem = ShoppingListItem(name: "Milk", todoItem: nil, owner: user)
        context.insert(shoppingItem)

        try context.save()
    }

    private func countAll<T: PersistentModel>(_ type: T.Type) throws -> Int {
        try context.fetch(FetchDescriptor<T>()).count
    }

    private func assertAllModelsWiped(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try countAll(TodoItem.self), 0, file: file, line: line)
        XCTAssertEqual(try countAll(Meal.self), 0, file: file, line: line)
        XCTAssertEqual(try countAll(Recipe.self), 0, file: file, line: line)
        XCTAssertEqual(try countAll(ShoppingListItem.self), 0, file: file, line: line)
        XCTAssertEqual(try countAll(TodoItemCategory.self), 0, file: file, line: line)
        XCTAssertEqual(try countAll(User.self), 0, file: file, line: line)
    }

    // MARK: - Tests

    func testDeleteAccountHappyPathOrder() async throws {
        try seedLocalData()
        defaults.set(Date(), forKey: "lastSync_test-uid")
        defaults.set(Date(), forKey: "unrelatedSetting")

        let service = makeService()
        try await service.deleteAccount(password: "secret")

        // Order: reauthenticate → remote wipe → auth account delete
        XCTAssertEqual(recorder.calls, ["reauth", "remote", "authDelete"])
        XCTAssertEqual(apiClient.deletedUIDs, ["test-uid"])

        // Local data wiped
        try assertAllModelsWiped()

        // Sync timestamps scrubbed, unrelated settings untouched
        XCTAssertNil(defaults.object(forKey: "lastSync_test-uid"))
        XCTAssertNotNil(defaults.object(forKey: "unrelatedSetting"))
    }

    func testDeleteAccountAbortsWhenReauthenticationFails() async throws {
        try seedLocalData()
        authProvider.reauthError = NSError(domain: "test", code: 1)

        let service = makeService()
        do {
            try await service.deleteAccount(password: "wrong")
            XCTFail("Expected reauthentication error")
        } catch {
            // expected
        }

        // Nothing beyond the failed reauth happened; local data intact
        XCTAssertEqual(recorder.calls, ["reauth"])
        XCTAssertEqual(try countAll(User.self), 1)
    }

    func testDeleteAccountAbortsBeforeLocalWipeWhenRemoteFails() async throws {
        try seedLocalData()
        apiClient.error = NSError(domain: "test", code: 2)

        let service = makeService()
        do {
            try await service.deleteAccount(password: "secret")
            XCTFail("Expected remote deletion error")
        } catch {
            // expected
        }

        // Remote failure must abort before local wipe and auth deletion,
        // so the attempt is safely retryable.
        XCTAssertEqual(recorder.calls, ["reauth", "remote"])
        XCTAssertEqual(try countAll(User.self), 1)
        XCTAssertEqual(try countAll(TodoItem.self), 1)
    }

    func testDeleteAccountRequiresSignedInUser() async throws {
        authProvider.currentUID = nil

        let service = makeService()
        do {
            try await service.deleteAccount(password: "secret")
            XCTFail("Expected notSignedIn error")
        } catch let error as AccountDeletionError {
            XCTAssertEqual(error, .notSignedIn)
        }
        XCTAssertEqual(recorder.calls, [])
    }
}
