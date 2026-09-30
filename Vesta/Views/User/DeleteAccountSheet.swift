import SwiftUI

/// Password confirmation sheet for account deletion. Firebase Auth requires
/// recent authentication before an account can be deleted, so the user
/// re-enters their password here.
struct DeleteAccountSheet: View {
    @Bindable var viewModel: UserProfileViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(
                        NSLocalizedString("Password", comment: "Password field placeholder"),
                        text: $viewModel.deleteAccountPassword
                    )
                    .textContentType(.password)
                    .disabled(viewModel.isDeletingAccount)
                } footer: {
                    Text(
                        NSLocalizedString(
                            "Enter your password to permanently delete your account and all associated data. This action cannot be undone.",
                            comment: "Account deletion explanation")
                    )
                }

                if let error = viewModel.deleteAccountError {
                    Section {
                        Text(error)
                            .foregroundColor(.red)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        viewModel.deleteAccount()
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isDeletingAccount {
                                ProgressView()
                            } else {
                                Text(
                                    NSLocalizedString(
                                        "Delete Account", comment: "Delete account button"))
                            }
                            Spacer()
                        }
                    }
                    .disabled(
                        viewModel.deleteAccountPassword.isEmpty || viewModel.isDeletingAccount)
                }
            }
            .navigationTitle(
                NSLocalizedString("Delete Account", comment: "Delete account sheet title")
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NSLocalizedString("Cancel", comment: "Cancel button")) {
                        dismiss()
                    }
                    .disabled(viewModel.isDeletingAccount)
                }
            }
            .interactiveDismissDisabled(viewModel.isDeletingAccount)
        }
        .onDisappear {
            viewModel.resetDeleteAccountFlow()
        }
    }
}
