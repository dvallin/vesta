import Combine
import SwiftData
import XCTest

@testable import Vesta

@MainActor
final class FriendManagementTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var mockClient: MockInviteAPIClient!
    private var inviteService: UserInviteService!

    override func setUp() {
        super.setUp()
        container = try! ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        context = container.mainContext
        mockClient = MockInviteAPIClient()
        inviteService = UserInviteService(modelContext: context, apiClient: mockClient)
    }

    override func tearDown() {
        container = nil
        context = nil
        mockClient = nil
        inviteService = nil
        super.tearDown()
    }

    // MARK: - Mock API Client

    private final class MockInviteAPIClient: InviteAPIClient {
        var sentInvites: [Invite] = []
        var removedPairs: [(currentUserUid: String, friendUid: String)] = []
        var shouldFail = false

        func sendInvite(_ invite: Invite) -> AnyPublisher<Void, Error> {
            if shouldFail {
                return Fail(error: NSError(domain: "test", code: 1)).eraseToAnyPublisher()
            }
            sentInvites.append(invite)
            return Just(()).setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        func acceptInvite(_ invite: Invite) -> AnyPublisher<Void, Error> {
            if shouldFail {
                return Fail(error: NSError(domain: "test", code: 1)).eraseToAnyPublisher()
            }
            return Just(()).setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        func declineInvite(_ invite: Invite) -> AnyPublisher<Void, Error> {
            if shouldFail {
                return Fail(error: NSError(domain: "test", code: 1)).eraseToAnyPublisher()
            }
            return Just(()).setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        func removeFriend(currentUserUid: String, friendUid: String) -> AnyPublisher<Void, Error> {
            if shouldFail {
                return Fail(error: NSError(domain: "test", code: 1)).eraseToAnyPublisher()
            }
            removedPairs.append((currentUserUid, friendUid))
            return Just(()).setFailureType(to: Error.self).eraseToAnyPublisher()
        }
    }

    // MARK: - Duplicate & Self Invite Prevention Tests

    func testSendInviteRejectsSelfInvite() {
        let currentUser = User(uid: "alice-uid", email: "alice@example.com", displayName: "Alice")
        context.insert(currentUser)

        let viewModel = AddFriendViewModel()
        viewModel.configure(inviteService: inviteService)

        let selfResult = UserSearchResult(
            uid: "alice-uid", email: "alice@example.com", displayName: "Alice", photoURL: nil)
        viewModel.sendInvite(to: selfResult, currentUser: currentUser)

        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertTrue(mockClient.sentInvites.isEmpty)
    }

    func testSendInviteRejectsExistingFriend() {
        let currentUser = User(uid: "alice-uid", email: "alice@example.com", displayName: "Alice")
        let friend = User(uid: "bob-uid", email: "bob@example.com", displayName: "Bob")
        currentUser.friends = [friend]
        context.insert(currentUser)
        context.insert(friend)

        let viewModel = AddFriendViewModel()
        viewModel.configure(inviteService: inviteService)

        let bobResult = UserSearchResult(
            uid: "bob-uid", email: "bob@example.com", displayName: "Bob", photoURL: nil)
        viewModel.sendInvite(to: bobResult, currentUser: currentUser)

        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertTrue(mockClient.sentInvites.isEmpty)
    }

    func testSendInviteRejectsDuplicateSentInviteWithRandomUUID() {
        let currentUser = User(uid: "alice-uid", email: "alice@example.com", displayName: "Alice")
        // Invite UID is a random UUID (does NOT contain "bob-uid")
        let existingInvite = Invite(
            uid: UUID().uuidString,
            createdAt: Date(),
            senderUid: "alice-uid",
            recipientUid: "bob-uid"
        )
        existingInvite.owner = currentUser
        currentUser.sentInvites = [existingInvite]
        context.insert(currentUser)
        context.insert(existingInvite)

        let viewModel = AddFriendViewModel()
        viewModel.configure(inviteService: inviteService)

        let bobResult = UserSearchResult(
            uid: "bob-uid", email: "bob@example.com", displayName: "Bob", photoURL: nil)
        viewModel.sendInvite(to: bobResult, currentUser: currentUser)

        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertTrue(
            mockClient.sentInvites.isEmpty,
            "Must detect duplicate sent invite by recipientUid even when invite.uid is a random UUID"
        )
    }

    func testSendInviteRejectsWhenPendingReceivedInviteExists() {
        let currentUser = User(uid: "alice-uid", email: "alice@example.com", displayName: "Alice")
        let incomingInvite = Invite(
            uid: UUID().uuidString,
            createdAt: Date(),
            senderUid: "bob-uid",
            recipientUid: "alice-uid"
        )
        incomingInvite.owner = currentUser
        currentUser.receivedInvites = [incomingInvite]
        context.insert(currentUser)
        context.insert(incomingInvite)

        let viewModel = AddFriendViewModel()
        viewModel.configure(inviteService: inviteService)

        let bobResult = UserSearchResult(
            uid: "bob-uid", email: "bob@example.com", displayName: "Bob", photoURL: nil)
        viewModel.sendInvite(to: bobResult, currentUser: currentUser)

        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertTrue(mockClient.sentInvites.isEmpty)
    }

    // MARK: - Remove Friend Tests

    func testRemoveFriendRemovesRelationshipAndWipesFriendsCachedEntities() throws {
        let alice = User(uid: "alice-uid", email: "alice@example.com", displayName: "Alice")
        let bob = User(uid: "bob-uid", email: "bob@example.com", displayName: "Bob")
        alice.friends = [bob]
        context.insert(alice)
        context.insert(bob)

        // Seed Alice's own entities and Bob's shared entities
        let aliceTodo = TodoItem(title: "Alice Task", details: "", owner: alice)
        let bobTodo = TodoItem(title: "Bob Shared Task", details: "", owner: bob)
        let bobRecipe = Recipe(title: "Bob Shared Recipe", details: "", owner: bob)
        let bobShopping = ShoppingListItem(name: "Bob Milk", todoItem: nil, owner: bob)

        context.insert(aliceTodo)
        context.insert(bobTodo)
        context.insert(bobRecipe)
        context.insert(bobShopping)
        try context.save()

        let exp = expectation(description: "removeFriend completes")
        inviteService.removeFriend(friend: bob, currentUser: alice) { success in
            XCTAssertTrue(success)
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)

        XCTAssertEqual(mockClient.removedPairs.count, 1)
        XCTAssertEqual(mockClient.removedPairs.first?.currentUserUid, "alice-uid")
        XCTAssertEqual(mockClient.removedPairs.first?.friendUid, "bob-uid")

        XCTAssertTrue(alice.friends.isEmpty)

        // Bob's shared entities must be removed locally, while Alice's own entities remain
        let remainingTodos = try context.fetch(FetchDescriptor<TodoItem>())
        XCTAssertEqual(remainingTodos.map(\.title), ["Alice Task"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ShoppingListItem>()).count, 0)
    }
}
