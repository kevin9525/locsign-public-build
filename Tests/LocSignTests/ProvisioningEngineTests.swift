import Security
import XCTest
import XKit
@testable import LocSign

final class ProvisioningEngineTests: XCTestCase {
    func testLoginPersistsSessionRestoresOpaqueHandleAndLogoutClearsAccount() async throws {
        let fixture = try setup()
        let account = try await fixture.engine.logIn(appleID: " User@Example.com ", password: "synthetic-password", twoFactorCode: { nil })
        let restored = try await fixture.engine.restoreAccount()
        XCTAssertEqual(restored, account)
        let second = try engine(keychain: fixture.keychain, marker: fixture.marker, backend: fixture.backend)
        let restoredAgain = try await second.restoreAccount()
        XCTAssertEqual(restoredAgain?.id, account.id)
        try await fixture.engine.logout(account: account.appleID)
        let afterLogout = try await second.restoreAccount()
        XCTAssertNil(afterLogout)
    }

    func testLogoutDuringLoginRejectsLateResponseAndDoesNotRecreateCredentials() async throws {
        let fixture = try setup(delayedLogin: true)
        let task = Task { try await fixture.engine.logIn(appleID: "user@example.com", password: "synthetic-password", twoFactorCode: { nil }) }
        await fulfillment(of: [fixture.backend.loginStarted], timeout: 2)
        try await fixture.engine.logout(account: "user@example.com")
        fixture.backend.releaseLogin()
        do { _ = try await task.value; XCTFail("Late login accepted") } catch {}
        let restored = try await fixture.engine.restoreAccount()
        XCTAssertNil(restored)
        XCTAssertTrue(fixture.backend.invalidated)
    }

    func testCancelDuringProvisionBlocksLatePendingAndActiveWrites() async throws {
        let fixture = try setup(delayedProvision: true)
        let account = try await fixture.engine.logIn(appleID: "user@example.com", password: "synthetic-password", twoFactorCode: { nil })
        let request = ProvisioningRequest(accountID: account.id, teamID: "TEAM", ipaURL: URL(fileURLWithPath: "/synthetic.ipa"), deviceUDID: "UDID")
        let task = Task { try await fixture.engine.provision(request: request, confirmRevocation: { _ in false }) }
        await fulfillment(of: [fixture.backend.provisionStarted], timeout: 2)
        await fixture.engine.cancel()
        fixture.backend.releaseProvision()
        do { _ = try await task.value; XCTFail("Late material accepted") } catch {}
        XCTAssertTrue(fixture.backend.pendingWriteRejected)
    }

    func testInvalidAccountAndTeamNeverReachProvisioningBackend() async throws {
        let fixture = try setup()
        let account = try await fixture.engine.logIn(appleID: "user@example.com", password: "synthetic-password", twoFactorCode: { nil })
        for request in [ProvisioningRequest(accountID: UUID(), teamID: "TEAM", ipaURL: URL(fileURLWithPath: "/synthetic.ipa"), deviceUDID: "UDID"),
                        ProvisioningRequest(accountID: account.id, teamID: "FOREIGN", ipaURL: URL(fileURLWithPath: "/synthetic.ipa"), deviceUDID: "UDID")] {
            do { _ = try await fixture.engine.provision(request: request, confirmRevocation: { _ in true }); XCTFail("Foreign context accepted") }
            catch { XCTAssertEqual(error as? ProvisioningError, .invalidAccount) }
        }
        XCTAssertEqual(fixture.backend.provisionCalls, 0)
    }

    func testUnauthorizedAppIDLookupRequiresFreshLoginAndPreservesLocalSigningData() async throws {
        let failure = DeveloperServicesFailure(step: .findBundle, reason: .rejected(401))
        let f = try setup(failure: failure)
        let account = try await f.engine.logIn(appleID: "user@example.com", password: "synthetic", twoFactorCode: { nil })
        let retained = Data("synthetic local material".utf8)
        for key in ["active", "pending"] {
            try f.keychain.write(retained, account: account.appleID, provider: "signing-material-v1", team: "TEAM", key: key)
        }
        try f.keychain.write(JSONEncoder().encode(account), account: "", provider: "signing-material-v1", team: "", key: "account")
        let request = ProvisioningRequest(accountID: account.id, teamID: "TEAM", ipaURL: URL(fileURLWithPath: "/fixture.ipa"), deviceUDID: "UDID")
        do { _ = try await f.engine.provision(request: request, confirmRevocation: { _ in false }); XCTFail("Rejected request succeeded") }
        catch { XCTAssertEqual(error as? DeveloperServicesFailure, failure) }
        let reopened = try engine(keychain: f.keychain, marker: f.marker, backend: f.backend)
        let restored = try await reopened.restoreAccount()
        let signingAccount = try await reopened.restoreSigningAccount()
        XCTAssertNil(restored)
        XCTAssertEqual(signingAccount, account)
        for key in ["active", "pending"] {
            XCTAssertEqual(try f.keychain.read(account: account.appleID, provider: "signing-material-v1", team: "TEAM", key: key), retained)
        }
        let refreshed = try await reopened.logIn(appleID: account.appleID, password: "synthetic", twoFactorCode: { nil })
        let current = try await reopened.restoreAccount()
        XCTAssertNotEqual(refreshed.id, account.id)
        XCTAssertEqual(current, refreshed)
        XCTAssertEqual(f.backend.provisionCalls, 1)
    }

    func testForbiddenAndRateLimitDoNotInvalidateLogin() async throws {
        for code in [403, 429] {
            let failure = DeveloperServicesFailure(step: .findBundle, reason: .rejected(code))
            let f = try setup(failure: failure)
            let account = try await f.engine.logIn(appleID: "user@example.com", password: "synthetic", twoFactorCode: { nil })
            let request = ProvisioningRequest(accountID: account.id, teamID: "TEAM", ipaURL: URL(fileURLWithPath: "/fixture.ipa"), deviceUDID: "UDID")
            do { _ = try await f.engine.provision(request: request, confirmRevocation: { _ in false }); XCTFail("Failed request succeeded") }
            catch { XCTAssertEqual(error as? DeveloperServicesFailure, failure) }
            let restored = try await f.engine.restoreAccount()
            XCTAssertEqual(restored, account)
        }
    }

    func testLateUnauthorizedResponseDoesNotDiscardANewerLogin() async throws {
        let f = try setup(delayedProvision: true, failure: .init(step: .findBundle, reason: .rejected(401)))
        let old = try await f.engine.logIn(appleID: "user@example.com", password: "synthetic", twoFactorCode: { nil })
        let request = ProvisioningRequest(accountID: old.id, teamID: "TEAM", ipaURL: URL(fileURLWithPath: "/fixture.ipa"), deviceUDID: "UDID")
        let pending = Task { try await f.engine.provision(request: request, confirmRevocation: { _ in false }) }
        await fulfillment(of: [f.backend.provisionStarted], timeout: 2)
        let other = try engine(keychain: f.keychain, marker: f.marker, backend: f.backend)
        let fresh = try await other.logIn(appleID: old.appleID, password: "synthetic", twoFactorCode: { nil })
        f.backend.releaseProvision()
        do { _ = try await pending.value; XCTFail("Old operation succeeded") }
        catch { XCTAssertTrue(error is CancellationError) }
        let restored = try await other.restoreAccount()
        XCTAssertEqual(restored, fresh)
    }

    func testSupersededRequestStillDiscardsItsRejectedSession() async throws {
        let f = try setup(delayedProvision: true, failure: .init(step: .findBundle, reason: .rejected(401)))
        let account = try await f.engine.logIn(appleID: "user@example.com", password: "synthetic", twoFactorCode: { nil })
        let request = ProvisioningRequest(accountID: account.id, teamID: "TEAM", ipaURL: URL(fileURLWithPath: "/fixture.ipa"), deviceUDID: "UDID")
        let pending = Task { try await f.engine.provision(request: request, confirmRevocation: { _ in false }) }
        await fulfillment(of: [f.backend.provisionStarted], timeout: 2)
        await f.engine.cancel()
        f.backend.releaseProvision()
        do { _ = try await pending.value; XCTFail("Cancelled request succeeded") }
        catch { XCTAssertEqual(error as? ProvisioningError, .cancelled) }
        let restored = try await f.engine.restoreAccount()
        XCTAssertNil(restored)
    }

    func testUnauthorizedAccountOverviewAndRevocationRequireReauthentication() async throws {
        for step in [DeveloperServicesStep.listBundles, .revokeCertificate] {
            let failure = DeveloperServicesFailure(step: step, reason: .rejected(401))
            let f = try setup(failure: failure)
            let account = try await f.engine.logIn(appleID: "user@example.com", password: "synthetic", twoFactorCode: { nil })
            do {
                if step == .listBundles { _ = try await f.engine.accountOverview(accountID: account.id, teamID: "TEAM") }
                else {
                    try await f.engine.revokeCertificate(.init(id: "fixture", serialNumber: "1", name: "fixture", expiry: .distantFuture),
                                                         accountID: account.id, teamID: "TEAM")
                }
                XCTFail("Rejected request succeeded")
            } catch { XCTAssertEqual(error as? DeveloperServicesFailure, failure) }
            let restored = try await f.engine.restoreAccount()
            XCTAssertNil(restored)
        }
    }

    func testLockedKeychainRejectionSurvivesRelaunchAndRemovesOnlyTheOldSession() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let api = SpyProvisioningKeychainAPI()
        let failure = DeveloperServicesFailure(step: .findBundle, reason: .rejected(401))
        let f = try setup(failure: failure, keychain: ProvisioningKeychain(api: api, rejectionDefaults: defaults))
        let account = try await f.engine.logIn(appleID: "user@example.com", password: "synthetic", twoFactorCode: { nil })
        api.deleteStatus = errSecInteractionNotAllowed
        let request = ProvisioningRequest(accountID: account.id, teamID: "TEAM", ipaURL: URL(fileURLWithPath: "/fixture.ipa"), deviceUDID: "UDID")
        do { _ = try await f.engine.provision(request: request, confirmRevocation: { _ in false }); XCTFail("Rejected request succeeded") }
        catch { XCTAssertEqual(error as? DeveloperServicesFailure, failure) }
        let reopened = ProvisioningKeychain(api: api, rejectionDefaults: defaults)
        XCTAssertNotNil(try reopened.read(account: "", provider: "engine", team: "", key: "session"))
        XCTAssertNil(try reopened.restorableSession())
        api.deleteStatus = errSecSuccess
        XCTAssertNil(try reopened.restorableSession())
        XCTAssertNil(try reopened.read(account: "", provider: "engine", team: "", key: "session"))
    }

    func testProviderMismatchAndExpiredSessionRequireLogin() async throws {
        let fixture = try setup()
        _ = try await fixture.engine.logIn(appleID: "user@example.com", password: "synthetic-password", twoFactorCode: { nil })
        let other = try engine(keychain: fixture.keychain, marker: fixture.marker, backend: fixture.backend, endpoint: "https://other.invalid")
        let restored = try await other.restoreAccount()
        XCTAssertNil(restored)
        let expired = try setup(expired: true)
        do { _ = try await expired.engine.logIn(appleID: "user@example.com", password: "synthetic-password", twoFactorCode: { nil }); XCTFail("Expired session accepted") } catch {}
    }

    private struct Fixture { let engine: ProvisioningEngineLive; let keychain: ProvisioningKeychain; let marker: URL; let backend: EngineBackendFixture }
    private func setup(delayedLogin: Bool = false, delayedProvision: Bool = false, expired: Bool = false,
                       failure: DeveloperServicesFailure? = nil,
                       keychain: ProvisioningKeychain = ProvisioningKeychain(api: SpyProvisioningKeychainAPI())) throws -> Fixture {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("marker")
        addTeardownBlock { try? FileManager.default.removeItem(at: marker.deletingLastPathComponent()) }
        let backend = EngineBackendFixture(delayedLogin: delayedLogin, delayedProvision: delayedProvision, expired: expired, failure: failure)
        return Fixture(engine: try engine(keychain: keychain, marker: marker, backend: backend), keychain: keychain, marker: marker, backend: backend)
    }
    private func engine(keychain: ProvisioningKeychain, marker: URL, backend: EngineBackendFixture, endpoint: String = "https://fixture.invalid") throws -> ProvisioningEngineLive {
        try ProvisioningEngineLive(configuration: AnisetteProviderConfiguration(endpoint: URL(string: endpoint)!), keychain: keychain, markerURL: marker, makeBackend: { _ in backend })
    }
}

private final class EngineBackendFixture: ProvisioningBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var loginWaiter: CheckedContinuation<Void, Never>?
    private var provisionWaiter: CheckedContinuation<Void, Never>?
    let loginStarted = XCTestExpectation(description: "Login entered backend")
    let provisionStarted = XCTestExpectation(description: "Provision entered backend")
    private let delayedLogin: Bool
    private let delayedProvision: Bool
    private let expired: Bool
    private let failure: DeveloperServicesFailure?
    private var revoked = false
    private var rejected = false
    private var calls = 0
    var invalidated: Bool { lock.withLock { revoked } }
    var pendingWriteRejected: Bool { lock.withLock { rejected } }
    var provisionCalls: Int { lock.withLock { calls } }
    init(delayedLogin: Bool, delayedProvision: Bool, expired: Bool, failure: DeveloperServicesFailure?) {
        self.delayedLogin = delayedLogin; self.delayedProvision = delayedProvision; self.expired = expired
        self.failure = failure
    }
    func releaseLogin() { lock.withLock { loginWaiter?.resume(); loginWaiter = nil } }
    func releaseProvision() { lock.withLock { provisionWaiter?.resume(); provisionWaiter = nil } }
    func invalidate() { lock.withLock { revoked = true } }
    func logIn(appleID: String, password: String, twoFactorCode: @escaping TwoFactorCodeProvider) async throws -> AppleAccountSession {
        if delayedLogin {
            await withCheckedContinuation { continuation in
                lock.withLock { loginWaiter = continuation }
                loginStarted.fulfill()
            }
        }
        return AppleAccountSession(account: ProvisioningAccount(id: UUID(), appleID: appleID, teams: [.init(id: "TEAM", name: "Personal")]), token: .init(adsid: "synthetic-adsid", token: "synthetic-token", expiry: Date().addingTimeInterval(expired ? -3600 : 3600)), providerID: "omnisette-v3:https://fixture.invalid")
    }
    func provision(request: ProvisioningRequest, session: AppleAccountSession, store: any ProvisioningMaterialStoring,
                   confirmRevocation: @escaping @Sendable ([CertificateRevocation]) async -> Bool) async throws -> ProvisioningMaterial {
        lock.withLock { calls += 1 }
        if delayedProvision {
            await withCheckedContinuation { continuation in
                lock.withLock { provisionWaiter = continuation }
                provisionStarted.fulfill()
            }
        }
        if let failure { throw failure }
        do { try await store.savePending(.init(privateKeyPEM: Data("synthetic-key".utf8), csr: "synthetic-csr", certificate: nil)) }
        catch { lock.withLock { rejected = true }; throw error }
        return ProvisioningMaterial(privateKeyPEM: "synthetic-key", profileData: Data("synthetic-profile".utf8), certificateExpiry: Date().addingTimeInterval(3600), profileExpiry: Date().addingTimeInterval(3600))
    }
    func accountOverview(teamID: String, session: AppleAccountSession, store: any ProvisioningMaterialStoring,
                         localCertificateIDs: Set<String>) async throws -> DeveloperAccountOverview {
        if let failure { throw failure }
        return .init(certificates: [], appIDs: [], devices: [], loadedAt: Date())
    }
    func revokeCertificate(_ certificate: CertificateRevocation, teamID: String, session: AppleAccountSession,
                           store: any ProvisioningMaterialStoring) async throws {
        if let failure { throw failure }
    }
}
