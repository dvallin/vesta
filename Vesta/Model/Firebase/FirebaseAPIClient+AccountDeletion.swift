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
        // 1. Entities subcollection first: deleting a document does NOT delete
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

        // 2. Public directory entry (email / displayName / photoURL).
        try await db.collection("userDirectory").document(uid).delete()

        // 3. The user document itself (friendIds, invites, preferences).
        try await db.collection("users").document(uid).delete()
    }
}
