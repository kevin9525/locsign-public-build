import XCTest
import BackgroundTasks
import UIKit
import UserNotifications
@testable import LocSign

@MainActor
final class RenewalBackgroundStatusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testSuccessfulSubmissionReportsActualRequestDateAndConstraints() throws {
        let f = try fixture(rows: [row(expiryIn: 7 * 86400)])
        f.service.schedule()
        let request = try XCTUnwrap(f.system.submissions.last)
        XCTAssertEqual(request.identifier, "com.locsign.renew-apps")
        XCTAssertEqual(request.earliestBeginDate, now.addingTimeInterval(5 * 86400))
        XCTAssertTrue(request.requiresNetworkConnectivity)
        XCTAssertFalse(request.requiresExternalPower)
        XCTAssertEqual(f.service.scheduleState, .submitted(earliest: now.addingTimeInterval(5 * 86400), awaitingLocalData: false))
        XCTAssertEqual(f.service.lastScheduleCheck, now)
        XCTAssertEqual(f.system.cancelled, ["com.locsign.renew-apps"])
        XCTAssertFalse(f.renewal.isRunning)
        XCTAssertNil(f.settings.operationID)
    }

    func testSubmissionFailureReplacesOldSuccessAndRetryClearsFailure() throws {
        let f = try fixture(rows: [row(expiryIn: 3600)])
        f.service.schedule()
        for (code, issue) in [(1, RenewalSchedulingIssue.unavailable), (2, .tooManyRequests), (3, .notPermitted), (99, .unknown)] {
            f.system.submitError = NSError(domain: BGTaskScheduler.errorDomain, code: code,
                userInfo: [NSLocalizedDescriptionKey: "private-token-do-not-display"])
            f.service.schedule()
            XCTAssertEqual(f.service.scheduleState, .failed(issue))
            XCTAssertNil(f.service.scheduleState.earliestAttempt)
            XCTAssertFalse(f.service.scheduleState.guidance.contains("private-token"))
        }
        // A matching number from a different domain must not be misclassified.
        f.system.submitError = NSError(domain: "another.domain", code: 3)
        f.service.schedule()
        XCTAssertEqual(f.service.scheduleState, .failed(.unknown))
        f.system.submitError = nil
        f.service.schedule()
        XCTAssertEqual(f.service.scheduleState, .submitted(earliest: now.addingTimeInterval(900), awaitingLocalData: false))
    }

    func testDisablingClearsPriorRequestAndDisplayedTime() throws {
        let f = try fixture(rows: [row(expiryIn: 3600)])
        f.service.schedule()
        f.renewal.enabled = false
        f.service.schedule()
        XCTAssertEqual(f.service.scheduleState, .disabled)
        XCTAssertNil(f.service.scheduleState.earliestAttempt)
        XCTAssertEqual(f.system.submissions.count, 1)
        XCTAssertEqual(f.system.cancelled, ["com.locsign.renew-apps", "com.locsign.renew-apps"])
    }

    func testIneligibleAppsDoNotProduceAClaimedSchedule() throws {
        var disabled = row(expiryIn: 3600); disabled.autoRenew = false
        var unconfirmed = row(expiryIn: 3600); unconfirmed.installedAt = nil
        let own = row(expiryIn: 3600, bundleID: "com.locsign.current")
        let f = try fixture(rows: [disabled, unconfirmed, own])
        f.service.schedule()
        XCTAssertEqual(f.service.scheduleState, .noEligibleApps)
        XCTAssertNil(f.service.scheduleState.earliestAttempt)
        XCTAssertTrue(f.system.submissions.isEmpty)
    }

    func testUnreadableLibraryPreservesRetryOpportunityAndExplainsLocalData() throws {
        let f = try fixture(rows: [])
        try Data("corrupt".utf8).write(to: f.library.directory.appendingPathComponent("apps.json"))
        f.library.reload()
        XCTAssertNotNil(f.library.loadError)
        f.service.schedule()
        XCTAssertEqual(f.service.scheduleState, .submitted(earliest: now.addingTimeInterval(21600), awaitingLocalData: true))
        XCTAssertEqual(f.system.submissions.last?.earliestBeginDate, now.addingTimeInterval(21600))
    }

    func testRetryCooldownDeterminesEarliestSubmittedTime() throws {
        var app = row(expiryIn: 3600)
        app.nextAttempt = now.addingTimeInterval(7200)
        let f = try fixture(rows: [app])
        f.service.schedule()
        XCTAssertEqual(f.service.scheduleState.earliestAttempt, now.addingTimeInterval(7200))
        XCTAssertEqual(f.system.submissions.last?.earliestBeginDate, now.addingTimeInterval(7200))
    }

    func testRefreshingPermissionsNeverRequestsPermissionOrSchedulesWork() async throws {
        let f = try fixture(rows: [row(expiryIn: 3600)])
        for status in [UNAuthorizationStatus.notDetermined, .denied, .authorized, .provisional, .ephemeral] {
            f.system.authorization = status
            f.system.refreshStatus = .restricted
            await f.service.refreshSystemStatus()
            XCTAssertEqual(f.service.notificationAuthorization, status)
            XCTAssertEqual(f.service.backgroundRefreshStatus, .restricted)
            XCTAssertFalse(f.service.isRefreshingStatus)
        }
        XCTAssertEqual(f.system.permissionRequests, 0)
        XCTAssertTrue(f.system.submissions.isEmpty)
        XCTAssertTrue(f.system.cancelled.isEmpty)
        XCTAssertEqual(f.service.scheduleState, .notChecked)
        XCTAssertFalse(f.renewal.isRunning)
        XCTAssertNil(f.settings.operationID)
    }

    func testReturningFromSettingsRefreshesPermissionsDuringDeviceOperation() async throws {
        let f = try fixture(rows: [])
        let token = try XCTUnwrap(f.settings.beginOperation())
        defer { f.settings.endOperation(token) }
        f.system.authorization = .denied; f.system.refreshStatus = .denied
        await f.service.refreshSystemStatus()
        XCTAssertEqual(f.service.notificationAuthorization, .denied)
        XCTAssertEqual(f.service.backgroundRefreshStatus, .denied)
        f.system.authorization = .authorized; f.system.refreshStatus = .available
        await f.service.refreshSystemStatus()
        XCTAssertEqual(f.service.notificationAuthorization, .authorized)
        XCTAssertEqual(f.service.backgroundRefreshStatus, .available)
        XCTAssertEqual(f.settings.operationID, token)
    }

    func testLatePermissionReadCannotOverwriteMoreRecentRefresh() async throws {
        let f = try fixture(rows: [])
        f.system.authorization = .denied
        f.system.delayNextRead = true
        let old = Task { await f.service.refreshSystemStatus() }
        await fulfillment(of: [f.system.readEntered], timeout: 3)
        f.system.authorization = .authorized
        await f.service.refreshSystemStatus()
        XCTAssertEqual(f.service.notificationAuthorization, .authorized)
        XCTAssertFalse(f.service.isRefreshingStatus)
        f.system.releaseRead()
        await old.value
        XCTAssertEqual(f.service.notificationAuthorization, .authorized)
    }

    func testCancelledPermissionReadDoesNotPublishLateResult() async throws {
        let f = try fixture(rows: [])
        f.system.authorization = .authorized
        await f.service.refreshSystemStatus()
        f.system.authorization = .denied; f.system.delayNextRead = true
        let work = Task { await f.service.refreshSystemStatus() }
        await fulfillment(of: [f.system.readEntered], timeout: 3)
        work.cancel()
        f.system.releaseRead()
        await work.value
        XCTAssertEqual(f.service.notificationAuthorization, .authorized)
        XCTAssertFalse(f.service.isRefreshingStatus)
    }

    func testExplicitPermissionRequestPublishesSystemResultEvenWhenDenied() async throws {
        let f = try fixture(rows: [])
        f.system.permissionResult = false
        f.system.authorizationAfterRequest = .denied
        let denied = await f.service.requestNotifications()
        XCTAssertFalse(denied)
        XCTAssertEqual(f.service.notificationAuthorization, .denied)
        f.system.permissionResult = true
        f.system.authorizationAfterRequest = .authorized
        let allowed = await f.service.requestNotifications()
        XCTAssertTrue(allowed)
        XCTAssertEqual(f.service.notificationAuthorization, .authorized)
        XCTAssertEqual(f.system.permissionRequests, 2)
        XCTAssertTrue(f.system.submissions.isEmpty)
    }

    func testAutomaticPermissionRequestOnlyPromptsWhenEnabledAndUndecided() async throws {
        let f = try fixture(rows: [])
        f.renewal.enabled = false
        await f.service.requestNotificationsIfNeeded()
        XCTAssertEqual(f.system.permissionRequests, 0)
        f.renewal.enabled = true
        for status in [UNAuthorizationStatus.denied, .authorized, .provisional, .ephemeral] {
            f.system.authorization = status
            await f.service.requestNotificationsIfNeeded()
            XCTAssertEqual(f.service.notificationAuthorization, status)
        }
        XCTAssertEqual(f.system.permissionRequests, 0)
        f.system.authorization = .notDetermined
        f.system.authorizationAfterRequest = .authorized
        await f.service.requestNotificationsIfNeeded()
        XCTAssertEqual(f.system.permissionRequests, 1)
        XCTAssertEqual(f.service.notificationAuthorization, .authorized)
    }

    private func row(expiryIn seconds: TimeInterval, bundleID: String = "org.example.app") -> ManagedApp {
        var app = ManagedApp(id: UUID(), name: "Example", identity: .init(appleID: "test@example.com", teamID: "TEAM",
            deviceUDID: "DEVICE", originalBundleID: bundleID, signingBundleID: bundleID))
        app.sourceFile = UUID().uuidString + ".ipa"
        app.installedAt = now.addingTimeInterval(-86400)
        app.profileExpiry = now.addingTimeInterval(seconds)
        app.certificateExpiry = now.addingTimeInterval(30 * 86400)
        return app
    }

    private func fixture(rows: [ManagedApp]) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("Apps")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        struct Manifest: Encodable { let version = 1; let apps: [ManagedApp] }
        try JSONEncoder().encode(Manifest(apps: rows)).write(to: directory.appendingPathComponent("apps.json"))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let settings = InstallationSettings(directory: root.appendingPathComponent("Installation"), defaults: defaults)
        let library = ManagedAppLibrary(directory: directory)
        let account = AppleIDProvisioningModel(settings: settings)
        let renewal = AppRenewalCoordinator(settings: settings, library: library, account: account)
        let system = RenewalStatusSystemFixture()
        let service = RenewalBackgroundService(renewal: renewal, library: library, settings: settings,
            system: system, now: { self.now }, runningBundleID: "com.locsign.current")
        return Fixture(service: service, system: system, renewal: renewal, settings: settings, library: library)
    }

    private struct Fixture {
        let service: RenewalBackgroundService
        let system: RenewalStatusSystemFixture
        let renewal: AppRenewalCoordinator
        let settings: InstallationSettings
        let library: ManagedAppLibrary
    }
}

@MainActor
private final class RenewalStatusSystemFixture: RenewalSystemAccess {
    var authorization: UNAuthorizationStatus = .notDetermined
    var refreshStatus: UIApplication.BackgroundRefreshStatus = .available
    var permissionResult = true
    var authorizationAfterRequest: UNAuthorizationStatus = .authorized
    var permissionRequests = 0
    var submitError: Error?
    var submissions: [BGProcessingTaskRequest] = []
    var cancelled: [String] = []
    var delayNextRead = false
    let readEntered = XCTestExpectation(description: "permission read entered")
    private var continuation: CheckedContinuation<Void, Never>?
    var backgroundRefreshStatus: UIApplication.BackgroundRefreshStatus { refreshStatus }
    func notificationAuthorization() async -> UNAuthorizationStatus {
        let result = authorization
        if delayNextRead {
            delayNextRead = false
            await withCheckedContinuation { continuation = $0; readEntered.fulfill() }
        }
        return result
    }
    func requestNotifications() async -> Bool {
        permissionRequests += 1
        authorization = authorizationAfterRequest
        return permissionResult
    }
    func cancelRequest(identifier: String) { cancelled.append(identifier) }
    func submit(_ request: BGProcessingTaskRequest) throws {
        if let submitError { throw submitError }
        submissions.append(request)
    }
    func releaseRead() { continuation?.resume(); continuation = nil }
}
