import Combine
import FirebaseAuth
import Foundation
import OSLog
import SwiftData

class UserAuthService: ObservableObject {
    // MARK: - Logging
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.vesta",
        category: "UserAuthService"
    )

    @Published private(set) var currentUser: User?
    @Published private(set) var isAuthenticating = false

    private var cancellables = Set<AnyCancellable>()
    private var modelContext: ModelContext?
    private var userService: UserService
    private var authStateHandler: AuthStateDidChangeListenerHandle?

    public init(modelContext: ModelContext) {
        self.modelContext = modelContext
        logger.info("UserAuthService configured with ModelContext")

        userService = UserService(modelContext: modelContext)

        // Listen for Firebase auth state changes
        authStateHandler = Auth.auth().addStateDidChangeListener { [weak self] _, firebaseUser in
            self?.handleAuthStateChange(firebaseUser: firebaseUser)
        }
        logger.debug("Firebase auth state listener registered")
    }

    deinit {
        if let handler = authStateHandler {
            Auth.auth().removeStateDidChangeListener(handler)
            logger.debug("Firebase auth state listener removed")
        }
    }

    private func handleAuthStateChange(firebaseUser: FirebaseAuth.User?) {
        Task { @MainActor in
            self.applyAuthStateChange(firebaseUser: firebaseUser)
        }
    }

    private var isManualUserOverride = false

    @MainActor
    private func applyAuthStateChange(firebaseUser: FirebaseAuth.User?) {
        guard let modelContext = modelContext else {
            logger.error("Model context not configured in UserAuthService")
            return
        }

        if let firebaseUser = firebaseUser {
            isManualUserOverride = false
            // User signed in
            logger.info("Auth state changed: user signed in with UID: \(firebaseUser.uid)")

            if let existingUser = try? userService.fetchUnique(withUID: firebaseUser.uid) {
                // Update existing user; only mark dirty if profile fields actually changed
                // so cold launches don't force an unnecessary Firestore User write.
                logger.debug("Updating existing user with UID: \(firebaseUser.uid)")
                if existingUser.update(from: firebaseUser) {
                    existingUser.markAsDirty()
                }
                self.currentUser = existingUser
            } else {
                // Create new user
                logger.debug("Creating new user with UID: \(firebaseUser.uid)")
                let newUser = User(firebaseUser: firebaseUser)
                self.currentUser = newUser
                modelContext.insert(newUser)
            }

            do {
                try modelContext.save()
                logger.debug("User data saved successfully")
            } catch {
                logger.error("Failed to save user data: \(error.localizedDescription)")
            }
        } else {
            // User signed out (ignore if a unit test/preview manually injected a user)
            guard !isManualUserOverride else { return }
            logger.info("Auth state changed: user signed out")
            self.currentUser = nil
        }
    }

    // MARK: - Authentication Methods

    /// Maps Firebase Auth errors to user-friendly localized messages.
    static func mapAuthError(_ error: Error) -> Error {
        let nsError = error as NSError
        guard nsError.domain == AuthErrorDomain,
            let code = AuthErrorCode(rawValue: nsError.code)
        else {
            return error
        }

        let message: String
        switch code {
        case .invalidEmail:
            message = NSLocalizedString(
                "Please enter a valid email address.", comment: "Auth error: invalid email")
        case .wrongPassword, .invalidCredential, .userNotFound:
            message = NSLocalizedString(
                "Invalid email or password. Please try again.",
                comment: "Auth error: invalid credentials")
        case .emailAlreadyInUse:
            message = NSLocalizedString(
                "An account with this email address already exists.",
                comment: "Auth error: email already in use")
        case .weakPassword:
            message = NSLocalizedString(
                "Your password is too weak. Please use at least 6 characters.",
                comment: "Auth error: weak password")
        case .networkError:
            message = NSLocalizedString(
                "Network error. Please check your internet connection and try again.",
                comment: "Auth error: network error")
        case .tooManyRequests:
            message = NSLocalizedString(
                "Too many attempts. Please wait a moment and try again.",
                comment: "Auth error: rate limited")
        case .userDisabled:
            message = NSLocalizedString(
                "This account has been disabled.", comment: "Auth error: user disabled")
        default:
            return error
        }

        return NSError(
            domain: nsError.domain,
            code: nsError.code,
            userInfo: [
                NSLocalizedDescriptionKey: message,
                NSUnderlyingErrorKey: error,
            ]
        )
    }

    func signIn(email: String, password: String) -> Future<User, Error> {
        return Future { [weak self] promise in
            guard let self = self else {
                let error = NSError(
                    domain: "UserAuthService", code: 0,
                    userInfo: [NSLocalizedDescriptionKey: "UserAuthService instance is nil"])
                self?.logger.error("Sign in failed: UserAuthService instance is nil")
                promise(.failure(error))
                return
            }

            self.logger.info("Attempting sign in for email: \(email)")
            self.isAuthenticating = true

            Auth.auth().signIn(withEmail: email, password: password) { authResult, error in
                if let error = error {
                    self.isAuthenticating = false
                    self.logger.error("Sign in failed: \(error.localizedDescription)")
                    promise(.failure(Self.mapAuthError(error)))
                    return
                }

                guard let firebaseUser = authResult?.user else {
                    self.isAuthenticating = false
                    let error = NSError(
                        domain: "UserAuthService", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "User not found after authentication"]
                    )
                    self.logger.error("Sign in succeeded but user is nil")
                    promise(.failure(error))
                    return
                }

                self.logger.info("Sign in successful for user: \(firebaseUser.uid)")

                // Synchronously apply the auth state on MainActor so currentUser is
                // guaranteed to be populated before resolving the promise.
                Task { @MainActor in
                    self.applyAuthStateChange(firebaseUser: firebaseUser)
                    self.isAuthenticating = false

                    guard let user = self.currentUser else {
                        let error = NSError(
                            domain: "UserAuthService", code: 1,
                            userInfo: [
                                NSLocalizedDescriptionKey: "User not found after authentication"
                            ])
                        self.logger.error("User not set in currentUser after successful sign in")
                        promise(.failure(error))
                        return
                    }

                    self.logger.debug("Sign in process completed successfully")
                    promise(.success(user))
                }
            }
        }
    }

    func signUp(email: String, password: String, displayName: String) -> Future<User, Error> {
        return Future { [weak self] promise in
            guard let self = self else {
                let error = NSError(
                    domain: "UserAuthService", code: 0,
                    userInfo: [NSLocalizedDescriptionKey: "UserAuthService instance is nil"])
                self?.logger.error("Sign up failed: UserAuthService instance is nil")
                promise(.failure(error))
                return
            }

            self.logger.info("Starting sign up process for email: \(email)")
            self.isAuthenticating = true

            Auth.auth().createUser(withEmail: email, password: password) { authResult, error in
                if let error = error {
                    self.logger.error("Firebase createUser failed: \(error.localizedDescription)")
                    if let errorCode = AuthErrorCode(rawValue: (error as NSError).code) {
                        self.logger.error("Firebase Auth Error Code: \(errorCode.rawValue)")
                    }
                    self.isAuthenticating = false
                    promise(.failure(Self.mapAuthError(error)))
                    return
                }

                guard let firebaseUser = authResult?.user else {
                    self.logger.error("authResult?.user is nil after successful createUser")
                    self.isAuthenticating = false
                    let error = NSError(
                        domain: "UserAuthService", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "User not created"])
                    promise(.failure(error))
                    return
                }

                self.logger.info(
                    "User created successfully in Firebase with UID: \(firebaseUser.uid)")
                self.logger.debug("Updating profile with displayName: \(displayName)")

                // Update display name
                let changeRequest = firebaseUser.createProfileChangeRequest()
                changeRequest.displayName = displayName

                changeRequest.commitChanges { error in
                    if let error = error {
                        self.logger.error("Failed to update profile: \(error.localizedDescription)")
                        self.isAuthenticating = false
                        promise(.failure(error))
                        return
                    }

                    self.logger.debug("Profile updated successfully, reloading user")

                    // Refresh the user to get updated profile
                    firebaseUser.reload { error in
                        if let error = error {
                            self.logger.error(
                                "Failed to reload user: \(error.localizedDescription)")
                            self.isAuthenticating = false
                            promise(.failure(error))
                            return
                        }

                        // Now handle the updated user
                        Task { @MainActor in
                            self.applyAuthStateChange(firebaseUser: firebaseUser)

                            guard let user = self.currentUser else {
                                self.logger.error("User not found after creation and reload")
                                let error = NSError(
                                    domain: "UserAuthService", code: 2,
                                    userInfo: [
                                        NSLocalizedDescriptionKey: "User not found after creation"
                                    ])
                                promise(.failure(error))
                                return
                            }

                            let db = FirebaseAPIClient().db
                            let userDocRef = db.collection("users").document(firebaseUser.uid)
                            do {
                                let document = try await userDocRef.getDocument()
                                if !document.exists {
                                    try await userDocRef.setData(user.toDTO())
                                    self.logger.info(
                                        "Firestore user document created for \(firebaseUser.uid)"
                                    )
                                }
                                // Always ensure the public directory entry exists
                                // (self-healing for accounts created before the
                                // userDirectory collection was introduced)
                                try await db.collection("userDirectory")
                                    .document(firebaseUser.uid)
                                    .setData(user.directoryDTO())
                            } catch {
                                self.logger.error(
                                    "Failed to create or check Firestore user document: \(error.localizedDescription)"
                                )
                                self.isAuthenticating = false
                                promise(.failure(error))
                                return
                            }

                            self.isAuthenticating = false
                            self.logger.info(
                                "Sign up completed successfully for user: \(user.uid)")
                            promise(.success(user))
                        }
                    }
                }
            }
        }
    }

    func signOut() -> Future<Void, Error> {
        return Future { [weak self] promise in
            self?.logger.info("Attempting to sign out user")
            self?.isManualUserOverride = false
            do {
                try Auth.auth().signOut()
                self?.currentUser = nil
                self?.logger.info("User signed out successfully")
                promise(.success(()))
            } catch {
                self?.logger.error("Sign out failed: \(error.localizedDescription)")
                promise(.failure(error))
            }
        }
    }

    func sendPasswordReset(email: String) -> Future<Void, Error> {
        return Future { [weak self] promise in
            let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedEmail.isEmpty else {
                let error = NSError(
                    domain: "UserAuthService", code: 3,
                    userInfo: [
                        NSLocalizedDescriptionKey: NSLocalizedString(
                            "Please enter your email address.",
                            comment: "Password reset empty email error")
                    ])
                promise(.failure(error))
                return
            }

            self?.logger.info("Sending password reset email to: \(trimmedEmail)")
            Auth.auth().sendPasswordReset(withEmail: trimmedEmail) { error in
                if let error = error {
                    self?.logger.error(
                        "Password reset failed: \(error.localizedDescription)")
                    promise(.failure(Self.mapAuthError(error)))
                } else {
                    self?.logger.info("Password reset email sent successfully")
                    promise(.success(()))
                }
            }
        }
    }

    func setCurrentUser(user: User) {
        logger.debug("Manually setting current user: \(user.uid)")
        self.isManualUserOverride = true
        self.currentUser = user
    }

    func updateUser() throws {
        guard let uid = currentUser?.uid else { return }
        if let user = try userService.fetchUnique(withUID: uid) {
            self.currentUser = user
        }
    }
}
