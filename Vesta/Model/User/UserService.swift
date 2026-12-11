import Foundation
import SwiftData

class UserService {
    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Fetch all users
    func fetchAll() throws -> [User] {
        let descriptor = FetchDescriptor<User>()
        return try modelContext.fetch(descriptor)
    }

    /// Fetch a user by their unique identifier
    func fetchUnique(withUID uid: String) throws -> User? {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allUsers = try modelContext.fetch(FetchDescriptor<User>())
        return allUsers.first { $0.uid == uid }
    }

    /// Fetch multiple users by their unique identifiers
    func fetchMany(withUIDs uids: [String]) throws -> [User] {
        // Fetch without predicate to avoid #Predicate macro issues in Release builds
        let allUsers = try modelContext.fetch(FetchDescriptor<User>())
        return allUsers.filter { uids.contains($0.uid) }
    }
}
