import SwiftUI

@MainActor
final class ApplicationServices: ObservableObject {
    let installation: InstallationSettings
    let account: AppleIDProvisioningModel
    let signing: SigningViewModel
    let library: ManagedAppLibrary
    let renewal: AppRenewalCoordinator
    let background: RenewalBackgroundService
    let location: LocationViewModel
    let ownRenewal: SelfRenewalModel
    let storage: StorageManagementModel
    private var activationTask: Task<Void, Never>?
    lazy var urls = AppURLHandler(signing: signing, teamID: { [weak self] in self?.account.teamID ?? "" },
        prepare: { [weak self] in await self?.prepareExternalImport() },
        blocked: { [weak self] in
            guard let self else { return true }
            return self.account.isBusy || self.renewal.isRunning
        }, callback: { [weak self] in self?.location.handleURL($0) })

    init() {
        let settings = InstallationSettings.live()
        let library = ManagedAppLibrary.live()
        let account = AppleIDProvisioningModel(settings: settings)
        let renewal = AppRenewalCoordinator(settings: settings, library: library, account: account)
        installation = settings; self.library = library; self.account = account; self.renewal = renewal
        let signing = SigningViewModel(settings: settings, library: library)
        self.signing = signing
        let store = StorageFileStore(libraryDirectory: library.directory, signedDirectory: SigningEngine.signedDirectory,
                                     temporaryDirectory: FileManager.default.temporaryDirectory)
        storage = StorageManagementModel(store: store, library: library, settings: settings,
                                         blocked: { signing.busy || renewal.isRunning || account.isBusy })
        background = RenewalBackgroundService(renewal: renewal, library: library, settings: settings)
        location = LocationViewModel(settings: settings)
        ownRenewal = SelfRenewalModel(defaults: settings.defaults)
        background.register()
    }
    func activate() async {
        location.markForeground()
        guard activationTask == nil, installation.operationID == nil, !urls.isOpening else { return }
        let task = Task { @MainActor in
            defer { activationTask = nil }
            await ownRenewal.refresh()
            await account.restore()
            if !urls.isOpening { await background.foreground() }
        }
        activationTask = task
        await task.value
    }

    private func prepareExternalImport() async {
        // Finish any local startup restoration before reading the selected team.
        // activate() sees isOpening and leaves the device available for this import.
        if let activationTask { await activationTask.value }
        else { await account.restore() }
    }
}

@main
struct LocSignApp: App {
    @StateObject private var services = ApplicationServices()

    var body: some Scene {
        WindowGroup { LocSignRootView(services: services) }
    }
}

private struct LocSignRootView: View {
    let services: ApplicationServices
    @ObservedObject private var urls: AppURLHandler
    @Environment(\.scenePhase) private var phase

    init(services: ApplicationServices) {
        self.services = services
        _urls = ObservedObject(wrappedValue: services.urls)
    }

    var body: some View {
        TabView(selection: $urls.selectedTab) {
            SigningView(settings: services.installation, model: services.signing, account: services.account,
                appsSection: AnyView(ManagedAppsSection(library: services.library, renewal: services.renewal,
                    settings: services.installation, account: services.account, ownRenewal: services.ownRenewal,
                    background: services.background)))
                .tabItem { Label("签名", systemImage: "signature") }
                .tag(AppURLHandler.Tab.signing)
            LocationView(model: services.location, settings: services.installation)
                .tabItem { Label("定位", systemImage: "location.fill") }
                .tag(AppURLHandler.Tab.location)
            SettingsView(settings: services.installation, account: services.account, signing: services.signing,
                renewal: services.renewal, ownRenewal: services.ownRenewal, library: services.library,
                background: services.background, storage: services.storage)
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(AppURLHandler.Tab.settings)
        }
        // An accepted external document returns to the root signing page,
        // including when an idle settings sheet or nested page was open.
        .id(urls.navigationID)
        .onChange(of: urls.selectedTab, initial: true) { _, tab in
            // Manual renewals (and their certificate confirmations) run from the signing tab.
            services.renewal.manualConfirmationAvailable = tab == .signing && phase == .active
        }
        .task { await services.activate() }
        .task { await services.background.refreshSystemStatus() }
        .onOpenURL { url in
            Task {
                await urls.open(url)
                // A cold document launch may have deferred normal activation.
                // Resume self-install verification and renewal after the import.
                if url.isFileURL { await services.activate() }
            }
        }
        .alert("打开 IPA", isPresented: Binding(get: { urls.message != nil }, set: { if !$0 { urls.message = nil } })) {
            Button("好", role: .cancel) { urls.message = nil }
        } message: { Text(urls.message ?? "") }
        .onChange(of: phase) { _, value in
            services.renewal.manualConfirmationAvailable = urls.selectedTab == .signing && value == .active
            if value == .active {
                Task { await services.background.refreshSystemStatus() }
                Task { await services.activate() }
            }
            else if value == .background {
                services.location.markBackground()
                services.background.schedule()
            }
        }
    }
}
