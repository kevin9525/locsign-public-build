import Foundation
import ZIPFoundation

enum ProvisioningError: Error { case unsupportedIPA(String) }
enum LocSignError: Error { case install(String) }
struct ManagedApp {
    struct Pending { let sourceFile: String }
    let id: UUID, name: String, sourceFile: String?, pending: Pending?
}
@MainActor final class ManagedAppLibrary {
    let apps: [ManagedApp] = []
    func readManifest() throws -> [ManagedApp]? { nil }
}
@MainActor final class InstallationSettings {
    func beginOperation() -> UUID? { UUID() }
    func endOperation(_ id: UUID) {}
}

@main struct Probe {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let physical = root.resolvingSymlinksInPath()
        let alias = root.appendingPathComponent("alias")
        let target = root.appendingPathComponent("elsewhere")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: target)
        var failures: [String] = []
        let sample = URL(fileURLWithPath: CommandLine.arguments[1])
        var parents = [("default", root), ("physical", physical), ("alias", alias),
                       ("private-tmp", URL(fileURLWithPath: "/private/tmp", isDirectory: true))]
        let shortPath = root.path.hasPrefix("/private/") ? String(root.path.dropFirst(8)) : root.path
        if shortPath.hasPrefix("/var/") { parents.append(("explicit-private", URL(fileURLWithPath: "/private" + shortPath, isDirectory: true))) }
        for (label, parent) in parents {
            print("CHECK_ROOT", label, parent.path, parent.standardizedFileURL.path, parent.appendingPathComponent("uncreated").standardizedFileURL.path)
            do {
                let app = try ProvisioningIPAPreflight().inspect(sample, diagnosticRoot: parent)
                print("BREEZE", label, app.bundleID, app.extensions.count)
                if app.bundleID != "com.zephyr.breeze" || !app.extensions.isEmpty { failures.append(label) }
            } catch { print("BREEZE_ERROR", label, error); failures.append(label) }
        }
        let paths = ["Apps","SignedIPAs","tmp"].map { root.appendingPathComponent($0) }
        for path in paths { try fm.createDirectory(at: path, withIntermediateDirectories: true) }
        try Data(repeating: 1, count: 9).write(to: paths[1].appendingPathComponent(UUID().uuidString + ".ipa"))
        func store() -> StorageFileStore {
            StorageFileStore(libraryDirectory: paths[0], signedDirectory: paths[1], temporaryDirectory: paths[2])
        }
        let model = StorageManagementModel(store: store(), library: ManagedAppLibrary(), settings: InstallationSettings())
        let departing = Task { withUnsafeCurrentTask { $0?.cancel() }; try await model.refresh() }
        do { try await departing.value } catch { print("VIEW_CANCEL", error) }
        print("VIEW_SNAPSHOT", model.snapshot?.signedBytes as Any)
        if model.snapshot?.signedBytes != 9 { failures.append("view") }
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: paths[1].path)
        let old = store()
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: paths[1].path)
        let report = try old.scan(apps: [])
        print("PROTECTION", report.signedBytes, report.cleanup.count, report.warnings)
        if !report.warnings.contains(where: { $0.contains("重新打开") }) { failures.append("startup") }
        print("FAILED_CASES", failures)
        if !failures.isEmpty { exit(1) }
    }
}
