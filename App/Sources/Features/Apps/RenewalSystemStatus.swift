import BackgroundTasks
import UIKit
import UserNotifications

enum RenewalSchedulingIssue: Equatable {
    case unavailable, tooManyRequests, notPermitted, unknown
}

enum RenewalScheduleState: Equatable {
    case notChecked, disabled, noEligibleApps
    case submitted(earliest: Date, awaitingLocalData: Bool)
    case failed(RenewalSchedulingIssue)

    // State presentation will be implemented after the regression baseline.
    var earliestAttempt: Date? { nil }
    var guidance: String { "" }
}

@MainActor
protocol RenewalSystemAccess {
    var backgroundRefreshStatus: UIApplication.BackgroundRefreshStatus { get }
    func notificationAuthorization() async -> UNAuthorizationStatus
    func requestNotifications() async -> Bool
    func cancelRequest(identifier: String)
    func submit(_ request: BGProcessingTaskRequest) throws
}

@MainActor
final class SystemRenewalAccess: RenewalSystemAccess {
    var backgroundRefreshStatus: UIApplication.BackgroundRefreshStatus { UIApplication.shared.backgroundRefreshStatus }
    func notificationAuthorization() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
    func requestNotifications() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
    func cancelRequest(identifier: String) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
    func submit(_ request: BGProcessingTaskRequest) throws { try BGTaskScheduler.shared.submit(request) }
}
