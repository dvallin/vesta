import Foundation
import OSLog
import SwiftData

protocol EntityProcessor {
    var modelContext: ModelContext { get }
    var logger: Logger { get }

    func process(entities: [[String: Any]]) async throws
}

class BaseEntityProcessor {
    let modelContext: ModelContext
    let logger: Logger

    init(modelContext: ModelContext, logger: Logger) {
        self.modelContext = modelContext
        self.logger = logger
    }

    /// Reconciles a to-one relationship against a DTO, following the sync
    /// conventions: absent key → preserve local value; explicit null or empty
    /// string → clear; otherwise fetch the referenced entity and assign it.
    /// Unresolvable references preserve the current value — the referenced
    /// entity may not have been synced yet.
    @MainActor
    func reconcileRef<E: SyncableEntity, R: PersistentModel & SyncableEntity>(
        _ keyPath: ReferenceWritableKeyPath<E, R?>,
        of entity: E,
        from data: [String: Any],
        key: String,
        fetch: (String) throws -> R?
    ) {
        guard data.keys.contains(key) else { return }  // absent → preserve

        guard let id = data[key] as? String, !id.isEmpty else {
            entity[keyPath: keyPath] = nil  // explicit null/empty → clear
            return
        }

        guard entity[keyPath: keyPath]?.uid != id else { return }  // unchanged

        if let ref = try? fetch(id) {
            entity[keyPath: keyPath] = ref
        } else {
            logger.debug(
                "Unresolved reference \(key)=\(id) on \(String(describing: E.self)); preserving current value"
            )
        }
    }

    /// Reconciles a to-many relationship against a DTO: absent key → preserve;
    /// present (possibly empty) → make the local collection match the ID set.
    /// IDs that cannot be resolved locally are skipped (they may arrive in a
    /// later sync).
    @MainActor
    func reconcileMany<E: SyncableEntity, R: PersistentModel & SyncableEntity>(
        _ keyPath: ReferenceWritableKeyPath<E, [R]>,
        of entity: E,
        from data: [String: Any],
        key: String,
        fetchMany: ([String]) throws -> [R]
    ) {
        guard let ids = data[key] as? [String] else { return }  // absent → preserve

        let desired = Set(ids)
        var current = entity[keyPath: keyPath]
        let currentIds = Set(current.map { $0.uid })
        guard desired != currentIds else { return }  // unchanged

        current.removeAll { !desired.contains($0.uid) }
        let missing = desired.subtracting(current.map { $0.uid })
        if !missing.isEmpty, let found = try? fetchMany(Array(missing)) {
            current.append(contentsOf: found)
        }
        entity[keyPath: keyPath] = current
    }
}
