import LarkFMCore
import SwiftData

extension ModelActor {
    func saveOrRollback() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw PersistenceError.saveFailed(String(describing: error))
        }
    }
}
