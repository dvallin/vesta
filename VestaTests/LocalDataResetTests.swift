import SwiftData
import XCTest

@testable import Vesta

final class LocalDataResetTests: XCTestCase {
    var tempDirectory: URL!
    var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appending(path: "LocalDataResetTests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(
            at: tempDirectory, withIntermediateDirectories: true)
        suiteName = "LocalDataResetTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        defaults.removePersistentDomain(forName: suiteName)
        tempDirectory = nil
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func storeURL(named name: String = "default.store") -> URL {
        tempDirectory.appending(path: name)
    }

    private func createFile(_ url: URL, contents: String = "data") {
        FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: Data(contents.utf8))
    }

    // MARK: - Store file deletion

    func testDeletesStoreAndSidecarFiles() throws {
        let store = storeURL()
        createFile(store)
        createFile(storeURL(named: "default.store-wal"))
        createFile(storeURL(named: "default.store-shm"))
        let unrelated = storeURL(named: "unrelated.txt")
        createFile(unrelated)

        try LocalDataReset.resetLocalStore(storeURL: store, defaults: defaults)

        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path(percentEncoded: false)))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: storeURL(named: "default.store-wal").path(percentEncoded: false)))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: storeURL(named: "default.store-shm").path(percentEncoded: false)))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: unrelated.path(percentEncoded: false)),
            "Unrelated files must not be touched")
    }

    func testToleratesMissingStoreFiles() throws {
        // Nothing on disk — reset must not throw
        try LocalDataReset.resetLocalStore(storeURL: storeURL(), defaults: defaults)
    }

    func testDeletesOnlyExistingSidecars() throws {
        let store = storeURL()
        createFile(store)  // no -wal/-shm

        try LocalDataReset.resetLocalStore(storeURL: store, defaults: defaults)

        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path(percentEncoded: false)))
    }

    // MARK: - Sync timestamp reset

    func testRemovesLastSyncKeysOnly() throws {
        defaults.set(Date().timeIntervalSince1970, forKey: "lastSync_user-a")
        defaults.set(Date().timeIntervalSince1970, forKey: "lastSync_user-b")
        defaults.set("keep me", forKey: "someOtherSetting")

        try LocalDataReset.resetLocalStore(storeURL: storeURL(), defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "lastSync_user-a"))
        XCTAssertNil(defaults.object(forKey: "lastSync_user-b"))
        XCTAssertEqual(
            defaults.string(forKey: "someOtherSetting"), "keep me",
            "Unrelated defaults must be preserved")
    }

    func testFullResetClearsStoreAndSyncState() throws {
        let store = storeURL()
        createFile(store)
        createFile(storeURL(named: "default.store-wal"))
        defaults.set(Date().timeIntervalSince1970, forKey: "lastSync_user-a")

        try LocalDataReset.resetLocalStore(storeURL: store, defaults: defaults)

        XCTAssertFalse(FileManager.default.fileExists(atPath: store.path(percentEncoded: false)))
        XCTAssertNil(defaults.object(forKey: "lastSync_user-a"))
    }
}
