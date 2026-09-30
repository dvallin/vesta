import FirebaseCore
import SwiftData
import XCTest

@testable import Vesta

final class AppServicesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // AppServices builds Firebase-backed services; when tests run without the
        // app host having launched, the default app may not be configured yet.
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
    }

    @MainActor
    func testMakeInMemorySucceeds() throws {
        let services = try AppServices.make(isStoredInMemoryOnly: true)

        XCTAssertNotNil(services.container)
        XCTAssertNotNil(services.auth)
        XCTAssertNotNil(services.syncService)

        // The resulting container is usable
        let context = services.container.mainContext
        _ = try context.fetch(FetchDescriptor<TodoItem>())
    }
}
