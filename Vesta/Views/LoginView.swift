import Combine
import SwiftUI

struct LoginView: View {
    @EnvironmentObject var auth: UserAuthService

    @State private var email = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var isSignUp = false
    @State private var errorMessage: String?
    @State private var showingResetPasswordAlert = false
    @State private var resetPasswordEmail = ""
    @State private var showingResetConfirmationAlert = false
    @State private var resetConfirmationMessage = ""
    @State private var cancellables = Set<AnyCancellable>()

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(NSLocalizedString("Login Information", comment: "Login section header"))) {
                    TextField(NSLocalizedString("Email", comment: "Email field"), text: $email)
                        .keyboardType(.emailAddress)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)

                    SecureField(NSLocalizedString("Password", comment: "Password field"), text: $password)

                    if isSignUp {
                        TextField(NSLocalizedString("Display Name", comment: "Display name field"), text: $displayName)
                    }
                }

                if let errorMessage = errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundColor(.red)
                    }
                }

                Section {
                    Button(
                        isSignUp
                            ? NSLocalizedString("Sign Up", comment: "Sign up button")
                            : NSLocalizedString("Sign In", comment: "Sign in button")
                    ) {
                        if isSignUp {
                            signUp()
                        } else {
                            signIn()
                        }
                    }
                    .disabled(auth.isAuthenticating)

                    if !isSignUp {
                        Button(
                            NSLocalizedString(
                                "Forgot Password?", comment: "Forgot password button")
                        ) {
                            resetPasswordEmail = email
                            showingResetPasswordAlert = true
                        }
                        .disabled(auth.isAuthenticating)
                    }

                    if auth.isAuthenticating {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }

                Section {
                    Button(
                        isSignUp
                            ? NSLocalizedString(
                                "Already have an account? Sign In",
                                comment: "Switch to sign in button")
                            : NSLocalizedString(
                                "Need an account? Sign Up", comment: "Switch to sign up button")
                    ) {
                        isSignUp.toggle()
                        errorMessage = nil
                    }
                }

                Section {
                    Link(
                        NSLocalizedString("Privacy Policy", comment: "Privacy policy link"),
                        destination: AppConstants.privacyPolicyURL
                    )
                    .font(.footnote)
                }
            }
            .navigationTitle(
                isSignUp
                    ? NSLocalizedString("Create Account", comment: "Create account title")
                    : NSLocalizedString("Sign In", comment: "Sign in title")
            )
            .alert(
                NSLocalizedString("Reset Password", comment: "Reset password alert title"),
                isPresented: $showingResetPasswordAlert
            ) {
                TextField(
                    NSLocalizedString("Email", comment: "Email field"),
                    text: $resetPasswordEmail
                )
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Button(NSLocalizedString("Send Reset Link", comment: "Send reset link button")) {
                    sendPasswordReset()
                }
                Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
            } message: {
                Text(
                    NSLocalizedString(
                        "Enter your account email address to receive a password reset link.",
                        comment: "Reset password alert message"))
            }
            .alert(
                NSLocalizedString(
                    "Password Reset Email Sent", comment: "Password reset confirmation title"),
                isPresented: $showingResetConfirmationAlert
            ) {
                Button(NSLocalizedString("OK", comment: "OK button"), role: .cancel) {}
            } message: {
                Text(resetConfirmationMessage)
            }
        }
    }

    private func signIn() {
        errorMessage = nil

        auth.signIn(email: email, password: password)
            .sink(
                receiveCompletion: { completion in
                    if case .failure(let error) = completion {
                        errorMessage = error.localizedDescription
                    }
                },
                receiveValue: { _ in }
            )
            .store(in: &cancellables)
    }

    private func signUp() {
        errorMessage = nil

        auth.signUp(email: email, password: password, displayName: displayName)
            .sink(
                receiveCompletion: { completion in
                    if case .failure(let error) = completion {
                        errorMessage = error.localizedDescription
                    }
                },
                receiveValue: { _ in }
            )
            .store(in: &cancellables)
    }

    private func sendPasswordReset() {
        errorMessage = nil
        let targetEmail = resetPasswordEmail.trimmingCharacters(in: .whitespacesAndNewlines)

        auth.sendPasswordReset(email: targetEmail)
            .receive(on: DispatchQueue.main)
            .sink(
                receiveCompletion: { completion in
                    switch completion {
                    case .finished:
                        resetConfirmationMessage = String(
                            format: NSLocalizedString(
                                "If an account exists for %@, a password reset link has been sent.",
                                comment: "Password reset confirmation message"),
                            targetEmail
                        )
                        showingResetConfirmationAlert = true
                    case .failure(let error):
                        errorMessage = error.localizedDescription
                    }
                },
                receiveValue: { _ in }
            )
            .store(in: &cancellables)
    }
}
