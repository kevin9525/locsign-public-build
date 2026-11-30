import Foundation
import Darwin

enum StorageFileUsage: Equatable, Sendable {
    case available(Int64), missing, unavailable
}

struct StorageAppUsage: Identifiable, Sendable {
    let id: UUID
    let name: String
    let source: StorageFileUsage?
    let pending: StorageFileUsage?
}

struct StorageCleanupPreview: Sendable {
    fileprivate let storeID: UUID
    fileprivate var files: [StorageCandidate] = []
    var bytes: Int64 { files.reduce(0) { $0 + $1.file.size } }
    var count: Int { files.count }
}

struct StorageSnapshot: Sendable {
    var apps: [StorageAppUsage] = []
    var retainedBytes: Int64 = 0
    var signedBytes: Int64 = 0
    var importedBytes: Int64 = 0
    var orphanBytes: Int64 = 0
    var warnings: [String] = []
    var cleanup: StorageCleanupPreview
}

struct StorageCleanupResult: Sendable {
    var removedCount = 0
    var removedBytes: Int64 = 0
    var skippedCount = 0
    var failedCount = 0
}

private enum StorageFolder: String, CaseIterable, Sendable {
    case library = "续签原 IPA", signed = "签名缓存", imported = "导入副本"

    func recognizes(_ name: String) -> Bool {
        let prefix = self == .imported ? "import-" : ""
        guard name.hasPrefix(prefix), name.hasSuffix(".ipa") else { return false }
        let stem = name.dropFirst(prefix.count).dropLast(4)
        return stem.utf8.count == 36 && UUID(uuidString: String(stem)) != nil
    }
}

private struct StorageIdentity: Equatable, Sendable {
    let device: dev_t, inode: ino_t
    let birthSeconds: Int, birthNanos: Int

    init(_ s: stat) {
        device = s.st_dev
        inode = s.st_ino
        birthSeconds = s.st_birthtimespec.tv_sec
        birthNanos = s.st_birthtimespec.tv_nsec
    }
}

private struct StorageFile: Equatable, Sendable {
    let identity: StorageIdentity
    let size: Int64
    let changeSeconds: Int, changeNanos: Int

    init(_ s: stat) {
        identity = StorageIdentity(s)
        size = s.st_size
        changeSeconds = s.st_ctimespec.tv_sec
        changeNanos = s.st_ctimespec.tv_nsec
    }
}

private struct StorageCandidate: Sendable {
    let folder: StorageFolder
    let name: String
    let file: StorageFile
}

private struct StorageInventory: Sendable {
    var directory: StorageIdentity?
    var files: [String: StorageFile] = [:]
    var unavailable: Set<String> = []
    var couldList = true
}

struct StorageFileStore: Sendable {
    private let id = UUID()
    private let directories: [StorageFolder: URL]
    private let startup: [StorageFolder: StorageInventory]

    init(libraryDirectory: URL, signedDirectory: URL, temporaryDirectory: URL) {
        let paths: [StorageFolder: URL] = [.library: libraryDirectory, .signed: signedDirectory, .imported: temporaryDirectory]
        directories = paths
        startup = Dictionary(uniqueKeysWithValues: paths.map { ($0.key, Self.inventory($0.key, at: $0.value)) })
    }

    private static func openDirectory(_ url: URL) -> Int32 {
        // A trailing slash would ask the kernel to follow a final symlink.
        var path = url.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    }

    private static func inventory(_ folder: StorageFolder, at url: URL) -> StorageInventory {
        var result = StorageInventory()
        let fd = openDirectory(url)
        guard fd >= 0 else {
            result.couldList = errno == ENOENT
            return result
        }
        guard let stream = fdopendir(fd) else {
            close(fd)
            result.couldList = false
            return result
        }
        defer { closedir(stream) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { result.couldList = false; return result }
        result.directory = StorageIdentity(info)
        while true {
            errno = 0
            guard let entry = readdir(stream) else { result.couldList = errno == 0; break }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard folder.recognizes(name) else { continue }
            if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, (info.st_mode & S_IFMT) == S_IFREG {
                result.files[name] = StorageFile(info)
            } else {
                result.unavailable.insert(name)
            }
        }
        return result
    }

    private func recordsAreSafe(_ inventory: StorageInventory, readable: Bool, manifestPresent: Bool) -> Bool {
        readable && inventory.couldList && (manifestPresent || (inventory.files.isEmpty && inventory.unavailable.isEmpty))
    }

    private func references(_ apps: [ManagedApp]) -> Set<String> {
        Set(apps.flatMap { [$0.sourceFile, $0.pending?.sourceFile].compactMap { $0?.lowercased() } })
    }

    func scan(apps: [ManagedApp], libraryReadable: Bool = true, manifestPresent: Bool = true) throws -> StorageSnapshot {
        try Task.checkCancellation()
        let inventories = Dictionary(uniqueKeysWithValues: directories.map { ($0.key, Self.inventory($0.key, at: $0.value)) })
        let library = inventories[.library]!
        let safe = recordsAreSafe(library, readable: libraryReadable, manifestPresent: manifestPresent)
        let referenced = references(apps)
        var snapshot = StorageSnapshot(cleanup: StorageCleanupPreview(storeID: id))
        if !safe { snapshot.warnings.append("无法核对完整的续签记录，已暂停清理。请解锁手机后刷新。") }
        var usageByName: [String: StorageFileUsage] = [:]
        for (name, file) in library.files { usageByName[name.lowercased()] = .available(file.size) }
        for name in library.unavailable { usageByName[name.lowercased()] = .unavailable }
        func usage(_ name: String?) -> StorageFileUsage? {
            name.map { usageByName[$0.lowercased()] ?? (library.couldList ? .missing : .unavailable) }
        }
        snapshot.apps = apps.map { StorageAppUsage(id: $0.id, name: $0.name, source: usage($0.sourceFile), pending: usage($0.pending?.sourceFile)) }
        if snapshot.apps.contains(where: { $0.source == .missing || $0.pending == .missing }) {
            snapshot.warnings.append("部分记录的原 IPA 已缺失，相应 App 续签前需重新导入。")
        }
        for folder in StorageFolder.allCases {
            try Task.checkCancellation()
            let inventory = inventories[folder]!
            if !inventory.couldList || !inventory.unavailable.isEmpty {
                snapshot.warnings.append("部分\(folder.rawValue)无法读取或不是普通文件，已保留。")
            }
            let original = startup[folder]!
            if inventory.couldList, !inventory.files.isEmpty,
               !original.couldList || !original.unavailable.isDisjoint(with: inventory.files.keys) {
                snapshot.warnings.append("启动时未能核对部分\(folder.rawValue)。解锁后重新打开 LocSign，即可重新核对。")
            }
            for (name, file) in inventory.files {
                if folder == .library && referenced.contains(name.lowercased()) {
                    snapshot.retainedBytes += file.size
                    continue
                }
                switch folder {
                case .library: if safe { snapshot.orphanBytes += file.size }
                case .signed: snapshot.signedBytes += file.size
                case .imported: snapshot.importedBytes += file.size
                }
                if safe, inventory.couldList, original.couldList, original.directory == inventory.directory, original.files[name] == file {
                    snapshot.cleanup.files.append(StorageCandidate(folder: folder, name: name, file: file))
                }
            }
        }
        return snapshot
    }

    func clean(_ preview: StorageCleanupPreview, apps: [ManagedApp], libraryReadable: Bool = true,
               manifestPresent: Bool = true) throws -> StorageCleanupResult {
        try Task.checkCancellation()
        guard preview.storeID == id else { throw LocSignError.install("清理预览已失效，请刷新后重试。") }
        let library = Self.inventory(.library, at: directories[.library]!)
        guard recordsAreSafe(library, readable: libraryReadable, manifestPresent: manifestPresent) else {
            throw LocSignError.install("无法核对续签记录，已暂停清理。")
        }
        let referenced = references(apps)
        var result = StorageCleanupResult()
        for (folder, candidates) in Dictionary(grouping: preview.files, by: \.folder) {
            let fd = Self.openDirectory(directories[folder]!)
            guard fd >= 0 else {
                if errno == ENOENT || errno == ENOTDIR || errno == ELOOP { result.skippedCount += candidates.count }
                else { result.failedCount += candidates.count }
                continue
            }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, StorageIdentity(info) == startup[folder]?.directory else {
                result.skippedCount += candidates.count
                continue
            }
            for item in candidates {
                // Once any work has completed, return its actual counts on cancellation.
                if Task.isCancelled {
                    if result.removedCount == 0 { throw CancellationError() }
                    result.skippedCount = preview.count - result.removedCount - result.failedCount
                    return result
                }
                if folder == .library && referenced.contains(item.name.lowercased()) { result.skippedCount += 1; continue }
                guard fstatat(fd, item.name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    if errno == ENOENT { result.skippedCount += 1 } else { result.failedCount += 1 }
                    continue
                }
                guard (info.st_mode & S_IFMT) == S_IFREG, StorageFile(info) == item.file else {
                    result.skippedCount += 1
                    continue
                }
                if unlinkat(fd, item.name, 0) == 0 {
                    result.removedCount += 1
                    result.removedBytes += item.file.size
                } else if errno == ENOENT { result.skippedCount += 1 }
                else { result.failedCount += 1 }
            }
        }
        return result
    }
}
