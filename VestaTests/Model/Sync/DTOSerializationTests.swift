import FirebaseFirestore
import Foundation
import XCTest

@testable import Vesta

/// Tests the wire contract of `toDTO()`.
///
/// The documented sync convention (see `SyncableEntity`) is
/// "absent key → preserve local value, explicit null → clear". The null half of
/// that convention depends on a nil optional reaching Firestore as an explicit
/// null. `toDTO()` writes those fields with `value as Any`, which boxes a Swift
/// `Optional` rather than storing a value, and `sanitizeDTO` has no case for it —
/// so the boxed `Optional` is handed to Firestore as-is. These tests pin down
/// what actually happens at that boundary.
final class DTOSerializationTests: XCTestCase {

    private let client = FirebaseAPIClient()

    /// Fields a plain recipe leaves nil, so every one of them exercises the
    /// `value as Any` path with an empty `Optional`.
    private static let nilableRecipeFields = [
        "deletedAt", "expireAt", "seasonality", "difficulty", "sourceURL",
    ]

    private func recipeWithEveryOptionalNil() -> Recipe {
        let recipe = Fixtures.bolognese()
        recipe.deletedAt = nil
        recipe.expireAt = nil
        recipe.seasonality = nil
        recipe.difficulty = nil
        recipe.sourceURL = nil
        return recipe
    }

    func testNilOptionalsReachTheNSDictionaryBoundaryAsExplicitNulls() throws {
        let dto = client.sanitizeDTO(recipeWithEveryOptionalNil().toDTO())
        let bridged = dto as NSDictionary

        for field in Self.nilableRecipeFields {
            let value = bridged[field]
            XCTAssertTrue(
                value is NSNull,
                """
                "\(field)" must cross the Firestore boundary as an explicit null so the \
                receiving end can tell "clear this" apart from "absent, preserve local". \
                Got \(String(describing: value)) of type \(type(of: value)).
                """
            )
        }
    }

    /// A nil optional must not be silently dropped from the DTO: the key has to
    /// be present, otherwise the push carries no information and the field can
    /// never be cleared on the other device.
    func testNilOptionalsAreNotDroppedFromTheDTO() {
        let dto = client.sanitizeDTO(recipeWithEveryOptionalNil().toDTO())

        for field in Self.nilableRecipeFields {
            XCTAssertNotNil(
                dto[field],
                """
                "\(field)" must remain a key in the DTO; a missing key means \
                'preserve local value' on the receiving end, so a remote clear can never arrive.
                """
            )
        }
    }

    /// A populated date must still be converted for Firestore, i.e. the fix for
    /// the nil case must not regress the non-nil case.
    func testPopulatedDatesAreConvertedToTimestamps() {
        var recipe = recipeWithEveryOptionalNil()
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        recipe.createdAt = createdAt

        let dto = client.sanitizeDTO(recipe.toDTO())

        guard let timestamp = dto["createdAt"] as? Timestamp else {
            return XCTFail("createdAt should be sanitized into a Firestore Timestamp")
        }
        XCTAssertEqual(timestamp.dateValue().timeIntervalSince1970, createdAt.timeIntervalSince1970, accuracy: 0.001)
    }
}