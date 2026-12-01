import Foundation
import Combine

@MainActor
final class AppURLHandler: ObservableObject {
    enum Tab: Hashable { case signing, location, settings }
    @Published var selectedTab: Tab = .signing
    @Published var message: String?
    @Published private(set) var navigationID = UUID()
    @Published private(set) var isOpening = false

    init(signing: SigningViewModel, teamID: @escaping () -> String,
         prepare: @escaping () async -> Void = {}, blocked: @escaping () -> Bool = { false },
         callback: @escaping (URL) -> Void = { _ in }) {}

    func open(_ url: URL) async {}
}
