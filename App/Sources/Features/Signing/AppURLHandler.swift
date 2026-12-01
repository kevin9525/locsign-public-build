import Foundation
import Combine

@MainActor
final class AppURLHandler: ObservableObject {
    enum Tab: Hashable { case signing, location, settings }
    @Published var selectedTab: Tab = .signing
    @Published var message: String?
    @Published private(set) var navigationID = UUID()
    @Published private(set) var isOpening = false
    private let signing: SigningViewModel
    private let teamID: () -> String
    private let prepare: () async -> Void
    private let blocked: () -> Bool
    private let callback: (URL) -> Void

    private let busyMessage = "当前操作正在进行，请完成后再从“文件”打开 IPA。"

    init(signing: SigningViewModel, teamID: @escaping () -> String,
         prepare: @escaping () async -> Void = {}, blocked: @escaping () -> Bool = { false },
         callback: @escaping (URL) -> Void = { _ in }) {
        self.signing = signing
        self.teamID = teamID
        self.prepare = prepare
        self.blocked = blocked
        self.callback = callback
    }

    func open(_ url: URL) async {
        // Location callbacks may complete the very operation holding the lock.
        guard url.isFileURL else { callback(url); return }
        guard url.pathExtension.lowercased() == "ipa" else {
            message = "请选择 .ipa 文件。"
            return
        }
        guard !isOpening, !signing.busy else {
            message = busyMessage
            return
        }
        isOpening = true
        message = nil
        defer { isOpening = false }

        // Startup account restoration can be in flight. The account busy check
        // belongs after prepare, which awaits that restoration when necessary.
        await prepare()
        guard !Task.isCancelled else { message = "已取消导入。"; return }
        guard !signing.busy, !blocked() else {
            message = busyMessage
            return
        }
        selectedTab = .signing
        navigationID = UUID()
        let imported = await signing.importFile(url, as: .ipa)
        guard imported else {
            if message == nil { message = signing.error ?? "无法打开 IPA，请确认文件已下载并可读取。" }
            return
        }
        if let preview = signing.ipaPreview, preview.automaticSigningIssue == nil {
            await signing.restoreSigningIdentifier(teamID: teamID())
        }
    }
}
