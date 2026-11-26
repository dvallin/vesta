import FirebaseAuth

extension User {

    convenience init(firebaseUser: FirebaseAuth.User) {
        self.init(
            uid: firebaseUser.uid,
            email: firebaseUser.email,
            displayName: firebaseUser.displayName,
            photoURL: firebaseUser.photoURL?.absoluteString,
            isEmailVerified: firebaseUser.isEmailVerified,
            createdAt: firebaseUser.metadata.creationDate ?? Date(),
            lastSignInAt: firebaseUser.metadata.lastSignInDate ?? Date()
        )
    }

    /// Updates the local User from a FirebaseAuth.User and returns `true` only if
    /// user-visible profile fields (email, displayName, photoURL, isEmailVerified) changed.
    @discardableResult
    func update(from firebaseUser: FirebaseAuth.User) -> Bool {
        let newPhotoURL = firebaseUser.photoURL?.absoluteString
        let hasProfileChanges =
            self.email != firebaseUser.email
            || self.displayName != firebaseUser.displayName
            || self.photoURL != newPhotoURL
            || self.isEmailVerified != firebaseUser.isEmailVerified

        self.email = firebaseUser.email
        self.displayName = firebaseUser.displayName
        self.photoURL = newPhotoURL
        self.isEmailVerified = firebaseUser.isEmailVerified
        self.lastSignInAt = firebaseUser.metadata.lastSignInDate ?? Date()

        return hasProfileChanges
    }
}
