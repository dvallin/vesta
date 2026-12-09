import FirebaseFirestore
import Foundation

/// Remote side of account deletion (App Store guideline 5.1.1(v)).
///
/// A protocol so `AccountDeletionService` stays unit-testable without Firebase.
protocol AccountDeletionAPIClient {
    /// Deletes every piece of server-side data owned by the user: the entities
    /// subcollection, the public userDirectory entry and the user document.
    /// Idempotent — safe to re-run after a partial failure.
    func deleteAllUserData(uid: String) async throws
}

extension FirebaseAPIClient: AccountDeletionAPIClient {
    func deleteAllUserData(uid: String) async throws {
        // 1. Read the user's document to get friend list and invites before deletion
        let userDoc = try await db.collection("users").document(uid).getDocument()
        guard let userData = userDoc.data() else { return }

        let friendIds = userData["friendIds"] as? [String] ?? []
        let sentInvites = userData["sentInvites"] as? [[String: Any]] ?? []
        let receivedInvites = userData["receivedInvites"] as? [[String: Any]] ?? []

        // 2. Clean up friend references from friends' records
        for friendId in friendIds {
            let friendRef = db.collection("users").document(friendId)
            try await friendRef.updateData([
                "friendIds": FieldValue.arrayRemove([uid])
            ])
        }

        // 3. Clean up sent invites from recipients' records
        for invite in sentInvites {
            if let recipientUid = invite["recipientUid"] as? String {
                let recipientRef = db.collection("users").document(recipientUid)
                let recipientDoc = try await recipientRef.getDocument()
                if let recipientData = recipientDoc.data(),
                   var receivedInvites = recipientData["receivedInvites"] as? [[String: Any]] {
                    // Remove invites from the deleting user
                    receivedInvites.removeAll { ($0["senderUid"] as? String) == uid }
                    try await recipientRef.updateData([
                        "receivedInvites": receivedInvites
                    ])
                }
            }
        }

        // 4. Clean up received invites from senders' records
        for invite in receivedInvites {
            if let senderUid = invite["senderUid"] as? String {
                let senderRef = db.collection("users").document(senderUid)
                let senderDoc = try await senderRef.getDocument()
                if let senderData = senderDoc.data(),
                   var sentInvites = senderData["sentInvites"] as? [[String: Any]] {
                    // Remove invites to the deleting user
                    sentInvites.removeAll { ($0["recipientUid"] as? String) == uid }
                    try await senderRef.updateData([
                        "sentInvites": sentInvites
                    ])
                }
            }
        }

        // 5. Entities subcollection: deleting a document does NOT delete
        //    its subcollections in Firestore. Batched because a batch commit is
        //    limited to 500 writes.
        let entities = db.collection("users").document(uid).collection("entities")
        while true {
            let snapshot = try await entities.limit(to: 500).getDocuments()
            if snapshot.documents.isEmpty { break }
            let batch = db.batch()
            for document in snapshot.documents {
                batch.deleteDocument(document.reference)
            }
            try await batch.commit()
        }

        // 6. Public directory entry (email / displayName / photoURL).
        try await db.collection("userDirectory").document(uid).delete()

        // 7. The user document itself (friendIds, invites, preferences).
        try await db.collection("users").document(uid).delete()
    }
}
