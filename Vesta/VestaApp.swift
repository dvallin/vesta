import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import SwiftData
import SwiftUI
import os

@main
struct VestaApp: App {
    private static let logger = Logger(subsystem: "com.app.Vesta", category: "App")

    /// App bootstrap result: the container + service graph, or the error that
    /// prevented it. A failure shows a recovery screen instead of crashing.
    @State private var bootstrap: Result<AppServices, Error>

    init() {
        FirebaseApp.configure()
        NotificationManager.shared.setUp()
        _bootstrap = State(initialValue: Self.makeServices())
    }

    private static func makeServices() -> Result<AppServices, Error> {
        do {
            return .success(try AppServices.make())
        } catch {
            logger.error(
                "Failed to create ModelContainer: \(error.localizedDescription, privacy: .public)")
            return .failure(error)
        }
    }

    /// Non-destructive recovery: simply try to build the service graph again.
    private func retry() {
        bootstrap = Self.makeServices()
    }

    /// Destructive recovery: wipe the local store and sync state, then rebuild.
    /// The next sync performs a full fetch from the cloud.
    private func resetLocalData() {
        do {
            try LocalDataReset.resetLocalStore()
        } catch {
            Self.logger.error(
                "Failed to reset local data: \(error.localizedDescription, privacy: .public)")
        }
        bootstrap = Self.makeServices()
    }

    var body: some Scene {
        WindowGroup {
            switch bootstrap {
            case .success(let services):
                VestaMainPage()
                    .modelContainer(services.container)
                    .environmentObject(services.auth)
                    .environmentObject(services.syncService)
                    .environmentObject(services.inviteService)
                    .environmentObject(services.entitySharingService)
                    .environmentObject(services.cleanupService)
                    .environmentObject(DeepLinkManager.shared)
            case .failure(let error):
                RecoveryView(
                    errorMessage: error.localizedDescription,
                    onRetry: retry,
                    onReset: resetLocalData
                )
            }
        }
    }
}
