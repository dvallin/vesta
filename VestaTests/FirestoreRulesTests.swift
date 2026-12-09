import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import XCTest

/// Integration tests for `firestore.rules` against the Firebase Emulator Suite.
///
/// Run with the emulators up, e.g. from the repo root:
///   npx firebase-tools emulators:exec --only auth,firestore \
///     'xcodebuild test -project Vesta.xcodeproj -scheme Vesta \
///      -destination "platform=iOS Simulator,name=iPhone 16" \
///      -only-testing:VestaTests/FirestoreRulesTests'
///
/// Every test skips (not fails) when the emulator is not reachable, so normal
/// unit test runs are unaffected.
final class FirestoreRulesTests: XCTestCase {
    private static let projectID = "vesta-346611"
    private static let host = "127.0.0.1"
    private static let firestorePort = 8080
    private static let authPort = 9099
    private static let testPassword = "password123"

    private var app: FirebaseApp!
    private var db: Firestore!
    private var auth: Auth!

    // MARK: - Setup

    override func setUp() async throws {
        try await super.setUp()

        let reachable = await Self.isEmulatorReachable()
        try XCTSkipUnless(
            reachable,
            "Firebase Emulator Suite not reachable on \(Self.host):\(Self.firestorePort) "
                + "(start it via `npx firebase-tools emulators:exec --only auth,firestore …`)"
        )

        // Fresh, uniquely named FirebaseApp per test for full isolation.
        let options = FirebaseOptions(
            googleAppID: "1:123456789012:ios:0123456789abcdef012345",
            gcmSenderID: "123456789012")
        options.apiKey = "fake-api-key"  // the emulator does not validate the key
        options.projectID = Self.projectID
        options.bundleID = "com.app.Vesta"
        let name = "firestore-rules-tests-\(UUID().uuidString)"
        FirebaseApp.configure(name: name, options: options)
        app = FirebaseApp.app(name: name)

        db = Firestore.firestore(app: app)
        let settings = FirestoreSettings()
        settings.host = "\(Self.host):\(Self.firestorePort)"
        settings.isSSLEnabled = false
        settings.cacheSettings = MemoryCacheSettings()  // no persistence across tests
        db.settings = settings

        auth = Auth.auth(app: app)
        auth.useEmulator(withHost: Self.host, port: Self.authPort)

        try await Self.clearEmulatorState()
    }

    override func tearDown() async throws {
        db = nil
        auth = nil
        app = nil
        try await super.tearDown()
    }

    // MARK: - Emulator helpers

    private static func isEmulatorReachable() async -> Bool {
        guard let url = URL(string: "http://\(host):\(firestorePort)/") else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1
        do {
            _ = try await URLSession.shared.data(for: request)
            return true
        } catch {
            return false
        }
    }

    private static func clearEmulatorState() async throws {
        // Clear all Firestore documents
        let firestoreURL = URL(
            string:
                "http://\(host):\(firestorePort)/emulator/v1/projects/\(projectID)/databases/(default)/documents"
        )!
        var firestoreRequest = URLRequest(url: firestoreURL)
        firestoreRequest.httpMethod = "DELETE"
        _ = try await URLSession.shared.data(for: firestoreRequest)

        // Clear all Auth emulator accounts
        let authURL = URL(
            string: "http://\(host):\(authPort)/emulator/v1/projects/\(projectID)/accounts")!
        var authRequest = URLRequest(url: authURL)
        authRequest.httpMethod = "DELETE"
        _ = try await URLSession.shared.data(for: authRequest)
    }

    // MARK: - Test helpers

    /// Creates and signs in a fresh account on the Auth emulator.
    /// Returns the account's uid and email (needed to sign back in later).
    @discardableResult
    private func createAccount() async throws -> (uid: String, email: String) {
        let email = "user-\(UUID().uuidString)@example.com"
        let result = try await auth.createUser(withEmail: email, password: Self.testPassword)
        return (result.user.uid, email)
    }

    @discardableResult
    private func signIn(email: String) async throws -> String {
        let result = try await auth.signIn(withEmail: email, password: Self.testPassword)
        return result.user.uid
    }

    private func signOut() throws {
        try auth.signOut()
    }

    /// Creates a user document for the currently signed-in user (owner create).
    private func createOwnUserDocument(uid: String, extraFields: [String: Any] = [:]) async throws {
        var data: [String: Any] = [
            "uid": uid,
            "ownerId": uid,
            "isShared": false,
            "email": "\(uid)@example.com",
            "displayName": "User \(uid)",
            "friendIds": [String](),
            "sentInvites": [[String: Any]](),
            "receivedInvites": [[String: Any]](),
        ]
        for (key, value) in extraFields { data[key] = value }
        try await db.collection("users").document(uid).setData(data)
    }

    private func makeInvite(senderUid: String, recipientUid: String) -> [String: Any] {
        return [
            "uid": UUID().uuidString,
            "createdAt": Timestamp(date: Date(timeIntervalSince1970: 1_700_000_000)),
            "senderUid": senderUid,
            "senderEmail": "\(senderUid)@example.com",
            "recipientUid": recipientUid,
            "recipientEmail": "\(recipientUid)@example.com",
        ]
    }

    /// Asserts that the given operation is rejected with a Firestore
    /// permission-denied error (i.e. the security rules denied it).
    private func assertDenied(
        _ operation: @escaping () async throws -> Void,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            try await operation()
            XCTFail("Expected the security rules to deny this operation", file: file, line: line)
        } catch {
            let nsError = error as NSError
            XCTAssertEqual(nsError.domain, "FIRFirestoreErrorDomain", file: file, line: line)
            XCTAssertEqual(
                nsError.code, FirestoreErrorCode.permissionDenied.rawValue,
                "Expected permission-denied but got: \(error)", file: file, line: line)
        }
    }

    // MARK: - Authentication requirement

    func testUnauthenticatedCannotReadUserDocument() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)
        try signOut()

        await assertDenied {
            _ = try await self.db.collection("users").document(alice.uid).getDocument()
        }
    }

    // MARK: - users collection: reads

    func testOwnerCanReadAndWriteOwnDocument() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        let doc = try await db.collection("users").document(alice.uid).getDocument()
        XCTAssertTrue(doc.exists)

        try await db.collection("users").document(alice.uid).updateData([
            "displayName": "Alice"
        ])
        let updated = try await db.collection("users").document(alice.uid).getDocument()
        XCTAssertEqual(updated.data()?["displayName"] as? String, "Alice")
    }

    func testStrangerCannotGetUserDocument() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        _ = try await createAccount()  // signed in as Bob now

        await assertDenied {
            _ = try await self.db.collection("users").document(alice.uid).getDocument()
        }
    }

    func testStrangerCannotListOrQueryUsers() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        _ = try await createAccount()  // signed in as Bob now

        await assertDenied {
            _ = try await self.db.collection("users").getDocuments()
        }
        await assertDenied {
            _ = try await self.db.collection("users")
                .whereField("email", isEqualTo: "\(alice.uid)@example.com")
                .getDocuments()
        }
    }

    func testFriendCanReadUserDocument() async throws {
        // Create Bob first so his real uid can be embedded in Alice's friendIds
        let bob = try await createAccount()
        try signOut()
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid, extraFields: ["friendIds": [bob.uid]])
        try signOut()

        _ = try await signIn(email: bob.email)  // signed in as Bob again

        let doc = try await db.collection("users").document(alice.uid).getDocument()
        XCTAssertTrue(doc.exists, "Friends must be able to read each other's user documents")
        XCTAssertEqual(doc.data()?["uid"] as? String, alice.uid)
    }

    // MARK: - users collection: cross-user invite/friend handshake

    func testSendInviteShapedWriteAllowed() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        let bob = try await createAccount()  // signed in as Bob
        try await createOwnUserDocument(uid: bob.uid)

        // Bob sends an invite to Alice: writes into Alice's receivedInvites
        let invite = makeInvite(senderUid: bob.uid, recipientUid: alice.uid)
        try await db.collection("users").document(alice.uid).updateData([
            "receivedInvites": FieldValue.arrayUnion([invite]),
            "lastModified": FieldValue.serverTimestamp(),
        ])

        // Verify as the owner
        try signOut()
        _ = try await signIn(email: alice.email)
        let doc = try await db.collection("users").document(alice.uid).getDocument()
        let received = doc.data()?["receivedInvites"] as? [[String: Any]] ?? []
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?["senderUid"] as? String, bob.uid)
    }

    func testForgedInviteSenderDenied() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        _ = try await createAccount()  // signed in as Bob

        // Bob tries to write an invite with a spoofed senderUid into Alice's doc
        let forged = makeInvite(senderUid: "mallory", recipientUid: alice.uid)
        await assertDenied {
            try await self.db.collection("users").document(alice.uid).updateData([
                "receivedInvites": FieldValue.arrayUnion([forged])
            ])
        }
    }

    func testInviteAddressedToSomeoneElseDenied() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        let bob = try await createAccount()  // signed in as Bob

        // The invite claims a different recipient than the doc being written
        let wrongRecipient = makeInvite(senderUid: bob.uid, recipientUid: "carol")
        await assertDenied {
            try await self.db.collection("users").document(alice.uid).updateData([
                "receivedInvites": FieldValue.arrayUnion([wrongRecipient])
            ])
        }
    }

    func testSelfFriendAddWithoutInviteDenied() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        let bob = try await createAccount()  // signed in as Bob

        // Bob tries to add himself to Alice's friendIds without consuming an invite —
        // this is the privilege-escalation path (isFriend would start passing).
        await assertDenied {
            try await self.db.collection("users").document(alice.uid).updateData([
                "friendIds": FieldValue.arrayUnion([bob.uid])
            ])
        }
    }

    func testNonOwnerCannotRemoveReceivedInvites() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        let bob = try await createAccount()  // signed in as Bob
        let invite = makeInvite(senderUid: bob.uid, recipientUid: alice.uid)
        try await db.collection("users").document(alice.uid).updateData([
            "receivedInvites": FieldValue.arrayUnion([invite])
        ])

        // Bob (non-owner) must not be able to remove the invite from Alice's doc
        await assertDenied {
            try await self.db.collection("users").document(alice.uid).updateData([
                "receivedInvites": FieldValue.arrayRemove([invite])
            ])
        }
    }

    func testNonOwnerCannotRemoveSentInvitesAddressedToSomeoneElse() async throws {
        // Bob has a sent invite addressed to Carol
        let bob = try await createAccount()
        let invite = makeInvite(senderUid: bob.uid, recipientUid: "carol-not-mallory")
        try await createOwnUserDocument(uid: bob.uid, extraFields: ["sentInvites": [invite]])

        _ = try await createAccount()  // signed in as Mallory

        // Mallory must not be able to delete Bob's sent invite
        await assertDenied {
            try await self.db.collection("users").document(bob.uid).updateData([
                "sentInvites": FieldValue.arrayRemove([invite])
            ])
        }
    }

    func testAcceptInviteShapedWriteAllowed() async throws {
        // Create Alice first so her real uid can be embedded in Bob's sent invite
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)
        try signOut()

        // Bob signs in and stores a sent invite addressed to Alice on his own doc
        let bob = try await createAccount()
        let invite = makeInvite(senderUid: bob.uid, recipientUid: alice.uid)
        try await createOwnUserDocument(uid: bob.uid, extraFields: ["sentInvites": [invite]])
        try signOut()

        // Alice accepts: on Bob's doc, add herself to friendIds and consume the invite
        _ = try await signIn(email: alice.email)
        try await db.collection("users").document(bob.uid).updateData([
            "friendIds": FieldValue.arrayUnion([alice.uid]),
            "sentInvites": FieldValue.arrayRemove([invite]),
            "lastModified": FieldValue.serverTimestamp(),
        ])

        // Alice is now Bob's friend and can read his document
        let doc = try await db.collection("users").document(bob.uid).getDocument()
        let friendIds = doc.data()?["friendIds"] as? [String] ?? []
        XCTAssertEqual(friendIds, [alice.uid])
        let sentInvites = doc.data()?["sentInvites"] as? [[String: Any]] ?? []
        XCTAssertTrue(sentInvites.isEmpty)
    }

    func testAcceptInviteWithoutMatchingSentInviteDenied() async throws {
        let alice = try await createAccount()
        try signOut()

        // Bob's sent invite is addressed to Carol, not to Alice
        let bob = try await createAccount()
        let invite = makeInvite(senderUid: bob.uid, recipientUid: "carol")
        try await createOwnUserDocument(uid: bob.uid, extraFields: ["sentInvites": [invite]])
        try signOut()

        // Alice tries to add herself to Bob's friendIds by "consuming" Carol's invite
        _ = try await signIn(email: alice.email)
        await assertDenied {
            try await self.db.collection("users").document(bob.uid).updateData([
                "friendIds": FieldValue.arrayUnion([alice.uid]),
                "sentInvites": FieldValue.arrayRemove([invite]),
            ])
        }
    }

    func testNonOwnerCannotTouchOtherFields() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        _ = try await createAccount()  // signed in as Bob

        await assertDenied {
            try await self.db.collection("users").document(alice.uid).updateData([
                "displayName": "Hijacked"
            ])
        }
        await assertDenied {
            try await self.db.collection("users").document(alice.uid).updateData([
                "isOnHoliday": true
            ])
        }
    }

    func testFriendCanRemoveSelfFromOtherUsersFriendIds() async throws {
        let bob = try await createAccount()
        try signOut()
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid, extraFields: ["friendIds": [bob.uid]])
        try signOut()

        // Bob unfriends Alice: removes himself from Alice's friendIds
        _ = try await signIn(email: bob.email)
        try await db.collection("users").document(alice.uid).updateData([
            "friendIds": FieldValue.arrayRemove([bob.uid]),
            "lastModified": FieldValue.serverTimestamp(),
        ])

        try signOut()
        _ = try await signIn(email: alice.email)
        let doc = try await db.collection("users").document(alice.uid).getDocument()
        let friendIds = doc.data()?["friendIds"] as? [String] ?? []
        XCTAssertTrue(friendIds.isEmpty)
    }

    func testNonOwnerCannotRemoveThirdPartyFromFriendIds() async throws {
        let bob = try await createAccount()
        try signOut()
        let alice = try await createAccount()
        try await createOwnUserDocument(
            uid: alice.uid, extraFields: ["friendIds": [bob.uid, "carol-uid"]])
        try signOut()

        // Bob tries to remove Carol from Alice's friendIds — must be denied
        _ = try await signIn(email: bob.email)
        await assertDenied {
            try await self.db.collection("users").document(alice.uid).updateData([
                "friendIds": FieldValue.arrayRemove(["carol-uid"]),
                "lastModified": FieldValue.serverTimestamp(),
            ])
        }
    }

    // MARK: - userDirectory

    func testDirectoryIsQueryableByAnyAuthenticatedUser() async throws {
        let alice = try await createAccount()
        try await db.collection("userDirectory").document(alice.uid).setData([
            "uid": alice.uid,
            "email": "alice@example.com",
            "emailLowercase": "alice@example.com",
            "displayName": "Alice",
            "displayNameLowercase": "alice",
            "discoverable": true,
        ])

        _ = try await createAccount()  // signed in as Bob

        let snapshot = try await db.collection("userDirectory")
            .whereField("emailLowercase", isEqualTo: "alice@example.com")
            .getDocuments()
        XCTAssertEqual(snapshot.documents.count, 1)
        XCTAssertEqual(snapshot.documents.first?.documentID, alice.uid)
    }

    func testDirectoryNonDiscoverableUserIsNotQueryable() async throws {
        let alice = try await createAccount()
        try await db.collection("userDirectory").document(alice.uid).setData([
            "uid": alice.uid,
            "email": "alice@example.com",
            "emailLowercase": "alice@example.com",
            "displayName": "Alice",
            "displayNameLowercase": "alice",
            "discoverable": false,
        ])

        _ = try await createAccount()  // signed in as Bob

        let snapshot = try await db.collection("userDirectory")
            .whereField("emailLowercase", isEqualTo: "alice@example.com")
            .getDocuments()
        XCTAssertEqual(snapshot.documents.count, 0, "Non-discoverable users must not be returned by queries")
    }

    func testDirectoryWriteRejectsNonPublicFields() async throws {
        let alice = try await createAccount()

        await assertDenied {
            try await self.db.collection("userDirectory").document(alice.uid).setData([
                "uid": alice.uid,
                "email": "alice@example.com",
                "friendIds": ["someone"],  // not a public field
            ])
        }
    }

    func testDirectoryWriteRejectsNonOwner() async throws {
        let alice = try await createAccount()
        _ = try await createAccount()  // signed in as Bob

        await assertDenied {
            try await self.db.collection("userDirectory").document(alice.uid).setData([
                "uid": alice.uid,
                "displayName": "Impersonated Alice",
            ])
        }
    }

    func testDirectoryWriteRejectsMismatchedUidField() async throws {
        let alice = try await createAccount()

        await assertDenied {
            try await self.db.collection("userDirectory").document(alice.uid).setData([
                "uid": "someone-else",
                "displayName": "Alice",
            ])
        }
    }

    // MARK: - entities subcollection

    /// Creates Alice (with Bob in her friendIds) and one shared + one private entity.
    /// Returns the account credentials; the caller is signed in as Alice.
    private func setupAliceWithFriendBob() async throws -> (
        alice: (uid: String, email: String), bob: (uid: String, email: String)
    ) {
        let bob = try await createAccount()
        try signOut()
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid, extraFields: ["friendIds": [bob.uid]])
        try await db.collection("users").document(alice.uid).collection("entities")
            .document("shared-1")
            .setData([
                "ownerId": alice.uid, "isShared": true, "entityType": "TodoItem",
                "uid": "shared-1", "title": "Shared task",
            ])
        try await db.collection("users").document(alice.uid).collection("entities")
            .document("private-1")
            .setData([
                "ownerId": alice.uid, "isShared": false, "entityType": "TodoItem",
                "uid": "private-1", "title": "Private task",
            ])
        return (alice, bob)
    }

    func testFriendCanReadSharedEntity() async throws {
        let (alice, bob) = try await setupAliceWithFriendBob()
        try signOut()
        _ = try await signIn(email: bob.email)

        let doc = try await db.collection("users").document(alice.uid)
            .collection("entities").document("shared-1").getDocument()
        XCTAssertTrue(doc.exists)

        // The friend's sync query pattern (list) must also work
        let snapshot = try await db.collection("users").document(alice.uid)
            .collection("entities")
            .whereField("isShared", isEqualTo: true)
            .getDocuments()
        XCTAssertEqual(snapshot.documents.count, 1)
    }

    func testFriendCannotReadUnsharedEntity() async throws {
        let (alice, bob) = try await setupAliceWithFriendBob()
        try signOut()
        _ = try await signIn(email: bob.email)

        await assertDenied {
            _ = try await self.db.collection("users").document(alice.uid)
                .collection("entities").document("private-1").getDocument()
        }
    }

    func testStrangerCannotReadSharedEntity() async throws {
        let (alice, _) = try await setupAliceWithFriendBob()
        try signOut()
        _ = try await createAccount()  // signed in as Mallory

        await assertDenied {
            _ = try await self.db.collection("users").document(alice.uid)
                .collection("entities").document("shared-1").getDocument()
        }
    }

    func testFriendCanUpdateSharedEntityPreservingOwnerAndShared() async throws {
        let (alice, bob) = try await setupAliceWithFriendBob()
        try signOut()
        _ = try await signIn(email: bob.email)

        try await db.collection("users").document(alice.uid)
            .collection("entities").document("shared-1")
            .updateData([
                "title": "Updated by friend",
                "isShared": true,
                "ownerId": alice.uid,
            ])
    }

    func testFriendCannotChangeOwnerOfSharedEntity() async throws {
        let (alice, bob) = try await setupAliceWithFriendBob()
        try signOut()
        _ = try await signIn(email: bob.email)

        await assertDenied {
            try await self.db.collection("users").document(alice.uid)
                .collection("entities").document("shared-1")
                .updateData([
                    "ownerId": bob.uid,  // ownership transfer must not be possible
                    "isShared": true,
                ])
        }
    }

    func testFriendCannotUnshareEntity() async throws {
        let (alice, bob) = try await setupAliceWithFriendBob()
        try signOut()
        _ = try await signIn(email: bob.email)

        await assertDenied {
            try await self.db.collection("users").document(alice.uid)
                .collection("entities").document("shared-1")
                .updateData([
                    "isShared": false,
                    "ownerId": alice.uid,
                ])
        }
    }

    // MARK: - Account deletion

    /// The client-side account deletion flow (AccountDeletionService) relies on
    /// the rules permitting the owner to delete their entities, directory entry
    /// and user document. These tests lock that in.
    func testOwnerCanDeleteOwnDocuments() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)
        try await db.collection("users").document(alice.uid).collection("entities")
            .document("entity-1")
            .setData([
                "ownerId": alice.uid, "isShared": false, "entityType": "TodoItem",
                "uid": "entity-1", "title": "Task",
            ])
        try await db.collection("userDirectory").document(alice.uid).setData([
            "uid": alice.uid,
            "email": alice.email,
            "discoverable": true,
        ])

        try await db.collection("users").document(alice.uid).collection("entities")
            .document("entity-1").delete()
        try await db.collection("userDirectory").document(alice.uid).delete()
        try await db.collection("users").document(alice.uid).delete()

        let userDoc = try await db.collection("users").document(alice.uid).getDocument()
        XCTAssertFalse(userDoc.exists)
        let directoryDoc = try await db.collection("userDirectory").document(alice.uid)
            .getDocument()
        XCTAssertFalse(directoryDoc.exists)
    }

    func testStrangerCannotDeleteUserDocument() async throws {
        let alice = try await createAccount()
        try await createOwnUserDocument(uid: alice.uid)

        _ = try await createAccount()  // signed in as Bob now

        await assertDenied {
            try await self.db.collection("users").document(alice.uid).delete()
        }
    }

    func testStrangerCannotDeleteDirectoryEntry() async throws {
        let alice = try await createAccount()
        try await db.collection("userDirectory").document(alice.uid).setData([
            "uid": alice.uid,
            "email": alice.email,
            "discoverable": true,
        ])

        _ = try await createAccount()  // signed in as Bob now

        await assertDenied {
            try await self.db.collection("userDirectory").document(alice.uid).delete()
        }
    }

    func testFriendCannotDeleteOwnersEntity() async throws {
        let (alice, bob) = try await setupAliceWithFriendBob()
        try signOut()
        _ = try await signIn(email: bob.email)

        // Friends may read and update shared entities, but never delete them
        await assertDenied {
            try await self.db.collection("users").document(alice.uid)
                .collection("entities").document("shared-1").delete()
        }
    }

    func testAccountDeletionCleansUpFriendRecords() async throws {
        // Setup: Alice and Bob are friends with an invite between them
        let bob = try await createAccount()
        try await createOwnUserDocument(uid: bob.uid)
        try signOut()
        
        let alice = try await createAccount()
        try await createOwnUserDocument(
            uid: alice.uid,
            extraFields: [
                "friendIds": [bob.uid],
                "sentInvites": [
                    [
                        "uid": "invite-1",
                        "senderUid": alice.uid,
                        "recipientUid": bob.uid,
                        "senderEmail": alice.email,
                        "recipientEmail": bob.email
                    ]
                ]
            ]
        )
        
        // Add Alice to Bob's friends and receivedInvites
        try await db.collection("users").document(bob.uid).updateData([
            "friendIds": FieldValue.arrayUnion([alice.uid]),
            "receivedInvites": FieldValue.arrayUnion([
                [
                    "uid": "invite-1",
                    "senderUid": alice.uid,
                    "recipientUid": bob.uid,
                    "senderEmail": alice.email,
                    "recipientEmail": bob.email
                ]
            ])
        ])
        
        // Verify initial state
        var bobDoc = try await db.collection("users").document(bob.uid).getDocument()
        var bobData = bobDoc.data()!
        XCTAssertTrue((bobData["friendIds"] as? [String])?.contains(alice.uid) == true)
        XCTAssertEqual((bobData["receivedInvites"] as? [[String: Any]])?.count, 1)
        
        // Alice deletes her account (simulating AccountDeletionService logic)
        // 1. Remove Alice from Bob's friendIds
        try await db.collection("users").document(bob.uid).updateData([
            "friendIds": FieldValue.arrayRemove([alice.uid])
        ])
        
        // 2. Clean up receivedInvites from Bob's record
        bobDoc = try await db.collection("users").document(bob.uid).getDocument()
        bobData = bobDoc.data()!
        var receivedInvites = bobData["receivedInvites"] as? [[String: Any]] ?? []
        receivedInvites.removeAll { ($0["senderUid"] as? String) == alice.uid }
        try await db.collection("users").document(bob.uid).updateData([
            "receivedInvites": receivedInvites
        ])
        
        // Verify cleanup
        bobDoc = try await db.collection("users").document(bob.uid).getDocument()
        bobData = bobDoc.data()!
        XCTAssertFalse((bobData["friendIds"] as? [String])?.contains(alice.uid) == true,
            "Alice should be removed from Bob's friendIds")
        XCTAssertEqual((bobData["receivedInvites"] as? [[String: Any]])?.count, 0,
            "Invites from Alice should be removed from Bob's receivedInvites")
    }
}
