import SwiftUI

/// Shown when the local database cannot be opened at launch.
///
/// Offers a non-destructive retry and a destructive local-data reset; after a
/// reset the next sync performs a full fetch from the cloud (sync timestamps
/// are cleared by `LocalDataReset`).
struct RecoveryView: View {
    let errorMessage: String
    let onRetry: () -> Void
    let onReset: () -> Void

    @State private var showingResetConfirmation = false

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 56))
                .foregroundColor(.orange)

            Text(
                NSLocalizedString(
                    "Couldn't Open Local Data",
                    comment: "Recovery screen title when the local database fails to open")
            )
            .font(.title2)
            .fontWeight(.bold)

            Text(
                NSLocalizedString(
                    "The local database on this device could not be opened. Your data stored in the cloud is safe.",
                    comment: "Recovery screen explanation")
            )
            .font(.body)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)

            Text(errorMessage)
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Spacer()

            Button(action: onRetry) {
                Text(NSLocalizedString("Try Again", comment: "Recovery screen retry button"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button(role: .destructive) {
                showingResetConfirmation = true
            } label: {
                Text(
                    NSLocalizedString(
                        "Reset Local Data & Restore from Cloud",
                        comment: "Recovery screen reset button")
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .padding(32)
        .alert(
            NSLocalizedString(
                "Reset Local Data?", comment: "Recovery screen reset confirmation title"),
            isPresented: $showingResetConfirmation
        ) {
            Button(
                NSLocalizedString(
                    "Reset Local Data", comment: "Recovery screen reset confirmation button"),
                role: .destructive
            ) {
                onReset()
            }
            Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
        } message: {
            Text(
                NSLocalizedString(
                    "This deletes all local data on this device. Changes that were never synced will be lost. Your data stored in the cloud will be downloaded again.",
                    comment: "Recovery screen reset confirmation message")
            )
        }
    }
}

#Preview {
    RecoveryView(
        errorMessage: "SQLite error 11: database disk image is malformed",
        onRetry: {},
        onReset: {}
    )
}
