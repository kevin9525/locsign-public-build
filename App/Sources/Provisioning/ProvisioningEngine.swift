import Foundation

protocol ProvisioningEngine: Sendable {
    func logIn(appleID: String, password: String, twoFactorCode: @escaping TwoFactorCodeProvider) async throws -> ProvisioningAccount
    func restoreAccount() async throws -> ProvisioningAccount?
    func restoreSigningAccount() async throws -> ProvisioningAccount?
    func cachedMaterial(request: ProvisioningRequest) async throws -> ProvisioningMaterial?
    func provision(request: ProvisioningRequest, confirmRevocation: @escaping @Sendable ([CertificateRevocation]) async -> Bool) async throws -> ProvisioningMaterial
    func cancel() async
    func logout(account: String) async throws
    /// Read-only overview of the team's certificates, App IDs and devices.
    func accountOverview(accountID: UUID, teamID: String) async throws -> DeveloperAccountOverview
    /// Revokes one certificate after re-checking Apple's list; drops local use first.
    func revokeCertificate(_ certificate: CertificateRevocation, accountID: UUID, teamID: String) async throws
}

extension ProvisioningEngine {
    func restoreSigningAccount() async throws -> ProvisioningAccount? { nil }
    func cachedMaterial(request: ProvisioningRequest) async throws -> ProvisioningMaterial? { nil }
    func accountOverview(accountID: UUID, teamID: String) async throws -> DeveloperAccountOverview {
        throw ProvisioningError.invalidAccount
    }
    func revokeCertificate(_ certificate: CertificateRevocation, accountID: UUID, teamID: String) async throws {
        throw ProvisioningError.invalidAccount
    }
}

protocol ProvisioningBackend: Sendable {
    func logIn(appleID: String, password: String, twoFactorCode: @escaping TwoFactorCodeProvider) async throws -> AppleAccountSession
    func provision(request: ProvisioningRequest, session: AppleAccountSession, store: any ProvisioningMaterialStoring,
                   confirmRevocation: @escaping @Sendable ([CertificateRevocation]) async -> Bool) async throws -> ProvisioningMaterial
    func invalidate()
    func accountOverview(teamID: String, session: AppleAccountSession, store: any ProvisioningMaterialStoring,
                         localCertificateIDs: Set<String>) async throws -> DeveloperAccountOverview
    func revokeCertificate(_ certificate: CertificateRevocation, teamID: String, session: AppleAccountSession,
                           store: any ProvisioningMaterialStoring) async throws
}

extension ProvisioningBackend {
    func accountOverview(teamID: String, session: AppleAccountSession, store: any ProvisioningMaterialStoring,
                         localCertificateIDs: Set<String>) async throws -> DeveloperAccountOverview {
        throw ProvisioningError.invalidAccount
    }
    func revokeCertificate(_ certificate: CertificateRevocation, teamID: String, session: AppleAccountSession,
                           store: any ProvisioningMaterialStoring) async throws {
        throw ProvisioningError.invalidAccount
    }
}

actor ProvisioningEngineLive: ProvisioningEngine {
    typealias BackendFactory = @Sendable (String) throws -> any ProvisioningBackend
    private let configuration: AnisetteProviderConfiguration
    private let keychain: ProvisioningKeychain
    private let makeBackend: BackendFactory
    private let trustAnchors: [Data]?
    private var session: AppleAccountSession?
    private var backend: (any ProvisioningBackend)?
    private var generation = UUID()
    private static let materialNamespace = "signing-material-v1"

    init(configuration: AnisetteProviderConfiguration, keychain: ProvisioningKeychain, markerURL: URL,
         trustAnchors: [Data]? = nil, makeBackend: @escaping BackendFactory) throws {
        try keychain.prepareInstallation(markerURL: markerURL)
        self.configuration = configuration
        self.keychain = keychain
        self.trustAnchors = trustAnchors
        self.makeBackend = makeBackend
    }

    func logIn(appleID: String, password: String, twoFactorCode: @escaping TwoFactorCodeProvider) async throws -> ProvisioningAccount {
        let account = ProvisioningKeychain.normalize(appleID)
        guard !account.isEmpty, !password.isEmpty else { throw AppleAccountError.invalidCredentials }
        let operation = begin()
        let context = try makeBackend(account)
        backend = context
        let result: AppleAccountSession
        do {
            result = try await context.logIn(appleID: account, password: password, twoFactorCode: {
                guard await self.isCurrent(operation) else { return nil }
                let code = await twoFactorCode()
                return await self.isCurrent(operation) ? code : nil
            })
            try check(operation)
            guard result.account.appleID == account, result.providerID == configuration.providerID,
                  result.token.expiry > Date(), !result.token.adsid.isEmpty, !result.token.token.isEmpty,
                  !result.account.teams.isEmpty else { throw ProvisioningError.invalidAccount }
            // One atomic Keychain item contains the token and opaque account handle.
            try keychain.write(JSONEncoder().encode(result), account: "", provider: "engine", team: "", key: "session")
            session = result
            return result.account
        } catch {
            context.invalidate()
            if generation == operation { backend = nil }
            throw error
        }
    }

    func restoreAccount() async throws -> ProvisioningAccount? {
        try Task.checkCancellation()
        guard let saved = try keychain.restorableSession() else {
            session = nil
            return nil
        }
        guard saved.providerID == configuration.providerID, saved.token.expiry > Date(),
              !saved.token.token.isEmpty, !saved.token.adsid.isEmpty, !saved.account.teams.isEmpty else {
            backend?.invalidate()
            backend = nil
            session = nil
            try keychain.remove(account: "", provider: "engine", team: "", key: "session")
            // Provider changes invalidate authentication/ADI, while signing
            // identities use their own stable namespace and remain intact.
            for key in ["XTLLocalUserUID", "XTLADIProviderID", "XTLProvisioningInfo", "XTLRoutingInfo"] {
                try keychain.remove(account: saved.account.appleID, provider: saved.providerID,
                                    team: "", key: "anisette." + key)
            }
            return nil
        }
        session = saved
        return saved.account
    }

    func restoreSigningAccount() async throws -> ProvisioningAccount? {
        try Task.checkCancellation()
        return try savedSigningAccount()
    }

    private func savedSigningAccount() throws -> ProvisioningAccount? {
        guard let data = try keychain.read(account: "", provider: Self.materialNamespace, team: "", key: "account") else { return nil }
        let account = try JSONDecoder().decode(ProvisioningAccount.self, from: data)
        guard !account.appleID.isEmpty, !account.teams.isEmpty else { throw ProvisioningError.invalidAccount }
        return account
    }

    func cachedMaterial(request: ProvisioningRequest) async throws -> ProvisioningMaterial? {
        let operation = begin()
        let saved = try savedSigningAccount()
        let account = session?.account.id == request.accountID ? session?.account : saved
        guard let account, account.id == request.accountID,
              account.teams.contains(where: { $0.id == request.teamID }), !request.deviceUDID.isEmpty else {
            throw ProvisioningError.invalidAccount
        }
        try check(operation)
        guard let data = try keychain.read(account: account.appleID, provider: Self.materialNamespace,
                                          team: request.teamID, key: "active") else { return nil }
        let active = try JSONDecoder().decode(ActiveSigningMaterial.self, from: data)
        let app = try request.inspectedApp()
        guard active.bundleID == app.bundleID, active.deviceUDID == request.deviceUDID else { return nil }
        guard active.material.certificateExpiry > Date() else { return nil }
        let validator = try profileValidator()
        // Active identities carry their own certificate and key. A later failed
        // CSR/profile attempt may have replaced pending with another identity.
        let verified: ValidatedProvisioningProfile
        do {
            verified = try validator.validate(data: active.material.profileData,
                expectedBundleID: app.bundleID, expectedTeamID: request.teamID, expectedUDID: request.deviceUDID,
                expectedCertificateDER: active.certificateDER, privateKeyPEM: Data(active.material.privateKeyPEM.utf8))
        } catch ProfileValidationError.expired { return nil }
        // Every extension in this IPA must have its own still-valid cached profile.
        let extensions: CheckedExtensions
        do {
            guard let checked = try checkExtensions(active.material.extensions, app: app, validator: validator,
                    request: request, certificateDER: active.certificateDER,
                    privateKeyPEM: Data(active.material.privateKeyPEM.utf8)) else { return nil }
            extensions = checked
        } catch ProfileValidationError.expired { return nil }
        try check(operation)
        let profileExpiry = min(verified.expiry, extensions.profileExpiry)
        if let minimumProfileExpiry = request.minimumProfileExpiry {
            guard profileExpiry > minimumProfileExpiry else { return nil }
        }
        return ProvisioningMaterial(privateKeyPEM: active.material.privateKeyPEM, profileData: verified.raw,
            certificateExpiry: min(active.material.certificateExpiry, verified.certificateExpiry, extensions.certificateExpiry),
            profileExpiry: profileExpiry, signingBundleID: app.bundleID,
            extensionProfiles: extensions.profiles.isEmpty ? nil : extensions.profiles)
    }

    private func profileValidator() throws -> ProvisioningProfileValidator {
        if let trustAnchors { return ProvisioningProfileValidator(trustAnchors: trustAnchors) }
        return try .apple()
    }

    /// Validates each extension profile with the same CMS, team, device,
    /// certificate and key rules as the app. Returns nil when the profiles do
    /// not correspond exactly (one each) to the IPA's extensions.
    private func checkExtensions(_ items: [ExtensionProfileMaterial], app: ProvisioningApp,
                                 validator: ProvisioningProfileValidator, request: ProvisioningRequest,
                                 certificateDER: Data, privateKeyPEM: Data) throws -> CheckedExtensions? {
        guard items.sortedBundleIDs == app.extensions.map(\.bundleID).sorted() else { return nil }
        var result = CheckedExtensions()
        for item in items {
            let checked = try validator.validate(data: item.profileData, expectedBundleID: item.bundleID,
                expectedTeamID: request.teamID, expectedUDID: request.deviceUDID,
                expectedCertificateDER: certificateDER, privateKeyPEM: privateKeyPEM)
            result.profiles.append(.init(bundleID: item.bundleID, profileData: checked.raw, profileExpiry: checked.expiry))
            result.profileExpiry = min(result.profileExpiry, checked.expiry)
            result.certificateExpiry = min(result.certificateExpiry, checked.certificateExpiry)
        }
        return result
    }

    func provision(request: ProvisioningRequest, confirmRevocation: @escaping @Sendable ([CertificateRevocation]) async -> Bool) async throws -> ProvisioningMaterial {
        guard let session, session.account.id == request.accountID,
              session.account.teams.contains(where: { $0.id == request.teamID }),
              session.providerID == configuration.providerID, session.token.expiry > Date(),
              !request.deviceUDID.isEmpty else { throw ProvisioningError.invalidAccount }
        let operation = begin()
        let context = try makeBackend(session.account.appleID)
        backend = context
        let store = GuardedProvisioningStore(engine: self, operation: operation,
                                             account: session.account.appleID, team: request.teamID)
        do {
            let material = try await authenticatedRequest(session, operation: operation) {
                try await context.provision(request: request, session: session, store: store) { candidates in
                    guard await self.isCurrent(operation) else { return false }
                    let confirmed = await confirmRevocation(candidates)
                    return await self.isCurrent(operation) && confirmed
                }
            }
            try check(operation)
            guard let pending = try loadPending(operation: operation, account: session.account.appleID, team: request.teamID),
                  let certificate = pending.certificate, let der = certificate.der,
                  Data(material.privateKeyPEM.utf8) == pending.privateKeyPEM else { throw ProfileValidationError.certificate }
            let validator = try profileValidator()
            let app = try request.inspectedApp()
            // Independently enforce the backend's authenticated-material contract
            // before replacing active material; no plist dictionary is actor state.
            let verified = try validator.validate(data: material.profileData,
                expectedBundleID: app.bundleID,
                expectedTeamID: request.teamID, expectedUDID: request.deviceUDID,
                expectedCertificateDER: der, privateKeyPEM: pending.privateKeyPEM)
            guard let extensions = try checkExtensions(material.extensions, app: app, validator: validator,
                    request: request, certificateDER: der, privateKeyPEM: pending.privateKeyPEM) else {
                throw ProvisioningError.materialInvalid("扩展描述文件与 IPA 中的扩展不一致")
            }
            let profileExpiry = min(verified.expiry, extensions.profileExpiry)
            if let minimumProfileExpiry = request.minimumProfileExpiry {
                guard profileExpiry > minimumProfileExpiry else {
                    throw ProvisioningError.materialInvalid("描述文件有效期未延长，请稍后重试")
                }
            }
            let checkedMaterial = ProvisioningMaterial(privateKeyPEM: material.privateKeyPEM, profileData: verified.raw,
                certificateExpiry: min(certificate.expiry, verified.certificateExpiry, extensions.certificateExpiry),
                profileExpiry: profileExpiry, signingBundleID: app.bundleID,
                extensionProfiles: extensions.profiles.isEmpty ? nil : extensions.profiles)
            let active = ActiveSigningMaterial(certificateID: certificate.id, certificateDER: der, bundleID: verified.profile.bundleID,
                                              deviceUDID: request.deviceUDID, material: checkedMaterial)
            try check(operation)
            let previous = try keychain.read(account: session.account.appleID, provider: Self.materialNamespace,
                                             team: request.teamID, key: "active")
            try keychain.write(JSONEncoder().encode(active), account: session.account.appleID,
                               provider: Self.materialNamespace, team: request.teamID, key: "active")
            // This locator contains no authentication token and survives provider
            // changes/session expiry. Secrets remain in the scoped active item.
            do {
                try keychain.write(JSONEncoder().encode(session.account), account: "", provider: Self.materialNamespace,
                                   team: "", key: "account")
            } catch {
                // A failed locator commit must not replace the last usable active
                // identity. No suspension occurs between either write/rollback.
                if let previous {
                    try keychain.write(previous, account: session.account.appleID, provider: Self.materialNamespace,
                                       team: request.teamID, key: "active")
                } else {
                    try keychain.remove(account: session.account.appleID, provider: Self.materialNamespace,
                                        team: request.teamID, key: "active")
                }
                throw error
            }
            return checkedMaterial
        } catch {
            if generation == operation {
                context.invalidate()
                backend = nil
            }
            throw error
        }
    }

    func accountOverview(accountID: UUID, teamID: String) async throws -> DeveloperAccountOverview {
        let session = try currentSession(accountID: accountID, teamID: teamID)
        let operation = begin()
        let context = try makeBackend(session.account.appleID)
        backend = context
        defer { release(operation) }
        // The active identity may differ from pending after a failed later
        // attempt; both count as "in use" on the management page.
        var local = Set<String>()
        if let data = try keychain.read(account: session.account.appleID, provider: Self.materialNamespace,
                                        team: teamID, key: "active"),
           let active = try? JSONDecoder().decode(ActiveSigningMaterial.self, from: data) {
            local.insert(active.certificateID)
        }
        let store = GuardedProvisioningStore(engine: self, operation: operation,
                                             account: session.account.appleID, team: teamID)
        let overview = try await authenticatedRequest(session, operation: operation) {
            try await context.accountOverview(teamID: teamID, session: session, store: store, localCertificateIDs: local)
        }
        try check(operation)
        return overview
    }

    func revokeCertificate(_ certificate: CertificateRevocation, accountID: UUID, teamID: String) async throws {
        let session = try currentSession(accountID: accountID, teamID: teamID)
        let operation = begin()
        let context = try makeBackend(session.account.appleID)
        backend = context
        defer { release(operation) }
        // The guarded store removes matching pending/active material before the
        // remote revocation, so later installs request a new certificate.
        let store = GuardedProvisioningStore(engine: self, operation: operation,
                                             account: session.account.appleID, team: teamID)
        try await authenticatedRequest(session, operation: operation) {
            try await context.revokeCertificate(certificate, teamID: teamID, session: session, store: store)
        }
        try check(operation)
    }

    private func authenticatedRequest<Value: Sendable>(_ used: AppleAccountSession, operation: UUID,
                                                       _ request: () async throws -> Value) async throws -> Value {
        guard let current = try keychain.restorableSession() else { throw ProvisioningError.invalidAccount }
        guard current.account.id == used.account.id else { throw CancellationError() }
        do {
            return try await request()
        } catch {
            guard DeveloperServicesError.isUnauthorized(error) else { throw error }
            try check(operation)
            guard session?.account.id == used.account.id else { throw CancellationError() }
            session = nil
            guard keychain.discardRejectedSession(used.account.id) else { throw CancellationError() }
            throw error
        }
    }

    private func currentSession(accountID: UUID, teamID: String) throws -> AppleAccountSession {
        guard let session, session.account.id == accountID, !teamID.isEmpty,
              session.account.teams.contains(where: { $0.id == teamID }),
              session.providerID == configuration.providerID, session.token.expiry > Date() else {
            throw ProvisioningError.invalidAccount
        }
        return session
    }
    private func release(_ operation: UUID) {
        guard generation == operation else { return }
        backend?.invalidate()
        backend = nil
    }

    func cancel() async { _ = begin() }

    func logout(account: String) async throws {
        _ = begin()
        let normalized = ProvisioningKeychain.normalize(account)
        if session?.account.appleID == normalized { session = nil }
        if let data = try keychain.read(account: "", provider: "engine", team: "", key: "session"),
           try JSONDecoder().decode(AppleAccountSession.self, from: data).account.appleID == normalized {
            try keychain.remove(account: "", provider: "engine", team: "", key: "session")
        }
        try keychain.removeAll(account: normalized)
        if let saved = try savedSigningAccount(), saved.appleID == normalized {
            try keychain.remove(account: "", provider: Self.materialNamespace, team: "", key: "account")
        }
    }

    private func begin() -> UUID {
        generation = UUID()
        backend?.invalidate()
        backend = nil
        return generation
    }
    private func check(_ operation: UUID) throws {
        try Task.checkCancellation()
        guard generation == operation else { throw ProvisioningError.cancelled }
    }
    private func isCurrent(_ operation: UUID) -> Bool { generation == operation && !Task.isCancelled }

    fileprivate func loadPending(operation: UUID, account: String, team: String) throws -> PendingSigningMaterial? {
        try check(operation)
        return try keychain.read(account: account, provider: Self.materialNamespace, team: team, key: "pending")
            .map { try JSONDecoder().decode(PendingSigningMaterial.self, from: $0) }
    }
    fileprivate func savePending(_ material: PendingSigningMaterial, operation: UUID, account: String, team: String) throws {
        try check(operation)
        try keychain.write(JSONEncoder().encode(material), account: account, provider: Self.materialNamespace, team: team, key: "pending")
    }
    fileprivate func invalidateCertificate(_ id: String, operation: UUID, account: String, team: String) throws {
        try check(operation)
        if var pending = try loadPending(operation: operation, account: account, team: team), pending.certificate?.id == id {
            pending.certificate = nil
            try savePending(pending, operation: operation, account: account, team: team)
        }
        if let data = try keychain.read(account: account, provider: Self.materialNamespace, team: team, key: "active"),
           try JSONDecoder().decode(ActiveSigningMaterial.self, from: data).certificateID == id {
            try keychain.remove(account: account, provider: Self.materialNamespace, team: team, key: "active")
        }
    }
}

private struct ActiveSigningMaterial: Codable {
    let certificateID: String
    let certificateDER: Data
    let bundleID: String
    let deviceUDID: String
    let material: ProvisioningMaterial
}
private struct CheckedExtensions {
    var profiles: [ExtensionProfileMaterial] = []
    var profileExpiry = Date.distantFuture
    var certificateExpiry = Date.distantFuture
}
private struct GuardedProvisioningStore: ProvisioningMaterialStoring {
    let engine: ProvisioningEngineLive
    let operation: UUID
    let account: String
    let team: String
    func loadPending() async throws -> PendingSigningMaterial? {
        try await engine.loadPending(operation: operation, account: account, team: team)
    }
    func savePending(_ material: PendingSigningMaterial) async throws {
        try await engine.savePending(material, operation: operation, account: account, team: team)
    }
    func invalidateCertificate(id: String) async throws {
        try await engine.invalidateCertificate(id, operation: operation, account: account, team: team)
    }
}
