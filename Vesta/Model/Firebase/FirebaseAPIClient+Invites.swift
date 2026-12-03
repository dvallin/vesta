import Combine
import FirebaseFirestore
import Foundation
import os

// MARK: - Invite Management Extension
extension FirebaseAPIClient: InviteAPIClient {
    /// Sends an invite to another user
    /// - Parameter invite: The invite object to be sent
    /// - Returns: Publisher that emits void on success or an error
    func sendInvite(_ invite: Invite) -> AnyPublisher<Void, Error> {
        logger.info("Sending invite from user \(invite.senderUid) to user \(invite.recipientUid)")

        return Future<Void, Error> { [weak self] promise in
            guard let self = self else {
                promise(.failure(FirebaseError.unknown))
                return
            }

            let batch = self.db.batch()
            // Add the invite to each user's document
            let senderRef = self.db.collection("users").document(invite.senderUid)
            let recipientRef = self.db.collection("users").document(invite.recipientUid)

            let dto = invite.toDTO()
            let sanitizedDto = self.sanitizeDTO(dto)
            batch.updateData(
                [
                    "sentInvites": FieldValue.arrayUnion([sanitizedDto]),
                    "lastModified": FieldValue.serverTimestamp(),
                ], forDocument: senderRef)
            batch.updateData(
                [
                    "receivedInvites": FieldValue.arrayUnion([sanitizedDto]),
                    "lastModified": FieldValue.serverTimestamp(),
                ], forDocument: recipientRef)

            batch.commit { error in
                if let error = error {
                    self.logger.error(
                        "Failed to send invite: \(error.localizedDescription, privacy: .public)")
                    promise(.failure(error))
                } else {
                    self.logger.info(
                        "Successfully sent invite from \(invite.senderUid) to \(invite.recipientUid)"
                    )
                    promise(.success(()))
                }
            }
        }
        .eraseToAnyPublisher()
    }

    /// Accepts an invite from another user (only the recipient can accept)
    /// - Parameter invite: The invite object to be accepted
    /// - Returns: Publisher that emits void on success or an error
    func acceptInvite(_ invite: Invite) -> AnyPublisher<Void, Error> {
        logger.info(
            "User \(invite.recipientUid) accepting invite \(invite.uid) from \(invite.senderUid)")

        return Future<Void, Error> { [weak self] promise in
            guard let self = self else {
                promise(.failure(FirebaseError.unknown))
                return
            }

            // Create a batch operation
            let batch = self.db.batch()
            let dto = invite.toDTO()
            let sanitizedDto = self.sanitizeDTO(dto)

            // Update recipient document - add friend and remove received invite
            let recipientRef = self.db.collection("users").document(invite.recipientUid)
            batch.updateData(
                [
                    "friendIds": FieldValue.arrayUnion([invite.senderUid]),
                    "receivedInvites": FieldValue.arrayRemove([sanitizedDto]),
                    "lastModified": FieldValue.serverTimestamp(),
                ], forDocument: recipientRef)

            // Update sender document - add friend and remove sent invite
            let senderRef = self.db.collection("users").document(invite.senderUid)
            batch.updateData(
                [
                    "friendIds": FieldValue.arrayUnion([invite.recipientUid]),
                    "sentInvites": FieldValue.arrayRemove([sanitizedDto]),
                    "lastModified": FieldValue.serverTimestamp(),
                ], forDocument: senderRef)

            // Execute the batch
            batch.commit { error in
                if let error = error {
                    self.logger.error(
                        "Failed to accept invite: \(error.localizedDescription, privacy: .public)"
                    )
                    promise(.failure(error))
                } else {
                    self.logger.info(
                        "Successfully accepted invite, added \(invite.senderUid) and \(invite.recipientUid) as friends"
                    )
                    promise(.success(()))
                }
            }
        }
        .eraseToAnyPublisher()
    }

    /// Declines an invite from another user (only the recipient can decline)
    /// - Parameter invite: The invite object to be declined
    /// - Returns: Publisher that emits void on success or an error
    func declineInvite(_ invite: Invite) -> AnyPublisher<Void, Error> {

        logger.info(
            "User \(invite.recipientUid) declining invite \(invite.uid) from \(invite.senderUid)")

        return Future<Void, Error> { [weak self] promise in
            guard let self = self else {
                promise(.failure(FirebaseError.unknown))
                return
            }

            // Create a batch operation
            let batch = self.db.batch()
            let dto = invite.toDTO()
            let sanitizedDto = self.sanitizeDTO(dto)

            // Update recipient document - remove received invite
            let recipientRef = self.db.collection("users").document(invite.recipientUid)
            batch.updateData(
                [
                    "receivedInvites": FieldValue.arrayRemove([sanitizedDto]),
                    "lastModified": FieldValue.serverTimestamp(),
                ], forDocument: recipientRef)

            // Update sender document - remove sent invite
            let senderRef = self.db.collection("users").document(invite.senderUid)
            batch.updateData(
                [
                    "sentInvites": FieldValue.arrayRemove([sanitizedDto]),
                    "lastModified": FieldValue.serverTimestamp(),
                ], forDocument: senderRef)

            // Execute the batch
            batch.commit { error in
                if let error = error {
                    self.logger.error(
                        "Failed to decline invite: \(error.localizedDescription, privacy: .public)"
                    )
                    promise(.failure(error))
                } else {
                    self.logger.info(
                        "Successfully declined invite from \(invite.senderUid)"
                    )
                    promise(.success(()))
                }
            }
        }
        .eraseToAnyPublisher()
    }

    /// Removes a friend symmetrically from both users' `friendIds` arrays
    func removeFriend(currentUserUid: String, friendUid: String) -> AnyPublisher<Void, Error> {
        logger.info("Removing friend \(friendUid) for user \(currentUserUid)")

        return Future<Void, Error> { [weak self] promise in
            guard let self = self else {
                promise(.failure(FirebaseError.unknown))
                return
            }

            let batch = self.db.batch()

            let currentUserRef = self.db.collection("users").document(currentUserUid)
            batch.updateData(
                [
                    "friendIds": FieldValue.arrayRemove([friendUid]),
                    "lastModified": FieldValue.serverTimestamp(),
                ], forDocument: currentUserRef)

            let friendRef = self.db.collection("users").document(friendUid)
            batch.updateData(
                [
                    "friendIds": FieldValue.arrayRemove([currentUserUid]),
                    "lastModified": FieldValue.serverTimestamp(),
                ], forDocument: friendRef)

            batch.commit { error in
                if let error = error {
                    self.logger.error(
                        "Failed to remove friend: \(error.localizedDescription, privacy: .public)"
                    )
                    promise(.failure(error))
                } else {
                    self.logger.info(
                        "Successfully removed friend relationship between \(currentUserUid) and \(friendUid)"
                    )
                    promise(.success(()))
                }
            }
        }
        .eraseToAnyPublisher()
    }
}
