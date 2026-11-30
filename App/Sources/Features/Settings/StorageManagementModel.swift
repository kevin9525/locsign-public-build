import Foundation
import Combine

@MainActor
final class StorageManagementModel: ObservableObject {
    @Published private(set) var snapshot: StorageSnapshot?
    @Published private(set) var busy = false
    private let store: StorageFileStore
    private let library: ManagedAppLibrary
    private let settings: InstallationSettings
    private let blocked: @MainActor () -> Bool

    init(store: StorageFileStore, library: ManagedAppLibrary, settings: InstallationSettings,
         blocked: @escaping @MainActor () -> Bool = { false }) {
        self.store = store
        self.library = library
        self.settings = settings
        self.blocked = blocked
    }

    private func records() -> (apps: [ManagedApp], readable: Bool, present: Bool) {
        do {
            if let rows = try library.readManifest() { return (rows, true, true) }
            return (library.apps, library.apps.isEmpty, false)
        } catch { return (library.apps, false, false) }
    }

    private func scan() async throws -> StorageSnapshot {
        let state = records()
        let worker = Task.detached(priority: .utility) { [store] in
            try store.scan(apps: state.apps, libraryReadable: state.readable, manifestPresent: state.present)
        }
        // This read populates the shared model, including when another view
        // reopens it while the original requesting view is disappearing.
        return try await worker.value
    }

    func refresh() async throws {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        snapshot = try await scan()
    }

    func clean(_ preview: StorageCleanupPreview) async throws -> StorageCleanupResult {
        try Task.checkCancellation()
        guard !busy, !blocked(), let lock = settings.beginOperation() else {
            throw LocSignError.install("请等待当前操作完成后再清理。")
        }
        busy = true
        defer { busy = false; settings.endOperation(lock) }
        let state = records()
        let worker = Task.detached(priority: .utility) { [store] in
            try store.clean(preview, apps: state.apps, libraryReadable: state.readable, manifestPresent: state.present)
        }
        do {
            let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            if let updated = try? await scan() { snapshot = updated }
            return result
        } catch {
            if let updated = try? await scan() { snapshot = updated }
            throw error
        }
    }
}
