import BackgroundTasks
import UIKit
import UserNotifications

enum RenewalSchedulingIssue: Equatable {
    case unavailable, tooManyRequests, notPermitted, unknown

    init(error: Error) {
        let error = error as NSError
        guard error.domain == BGTaskScheduler.errorDomain else { self = .unknown; return }
        switch error.code {
        case BGTaskScheduler.Error.Code.unavailable.rawValue: self = .unavailable
        case BGTaskScheduler.Error.Code.tooManyPendingTaskRequests.rawValue: self = .tooManyRequests
        case BGTaskScheduler.Error.Code.notPermitted.rawValue: self = .notPermitted
        default: self = .unknown
        }
    }

    var guidance: String {
        switch self {
        case .unavailable:
            return "系统当前不允许后台调度。请检查 iOS 的“后台 App 刷新”和低电量模式，之后可重新提交请求；也可打开 LocSign 手动续签。"
        case .tooManyRequests:
            return "系统待处理的后台请求已达上限。可稍后重新提交，或在签名页手动续签。"
        case .notPermitted:
            return "系统不允许此后台任务，可能与当前安装版本的后台配置有关。请更新 LocSign 并查看诊断日志；暂时可手动续签。"
        case .unknown:
            return "后台请求未能提交。可重新提交或查看诊断日志，暂时在签名页手动续签。"
        }
    }
}

enum RenewalScheduleState: Equatable {
    case notChecked, disabled, noEligibleApps
    case submitted(earliest: Date, awaitingLocalData: Bool)
    case failed(RenewalSchedulingIssue)

    var earliestAttempt: Date? {
        if case .submitted(let date, _) = self { return date }
        return nil
    }

    var title: String {
        switch self {
        case .notChecked: return "尚无调度记录"
        case .disabled: return "自动续签已关闭"
        case .noEligibleApps: return "暂无可自动续签的记录"
        case .submitted: return "已提交后台请求"
        case .failed: return "后台请求提交失败"
        }
    }

    var guidance: String {
        switch self {
        case .notChecked:
            return "本次打开尚未安排后台任务。完成当前操作后，让 LocSign 进入后台再重新打开时会再次检查。"
        case .disabled:
            return "可返回设置开启自动续签，或在签名页手动续签。"
        case .noEligibleApps:
            return "需要已有确认安装记录、保存的原 IPA、有效期和开启的自动续签开关。待确认的安装先处理结果；LocSign 自身使用手动续签。"
        case .submitted(_, let awaitingLocalData):
            return awaitingLocalData
                ? "本地应用记录暂时无法读取，已安排稍后再检查。请解锁手机并重新打开 LocSign；实际执行由 iOS 决定。"
                : "iOS 已接受请求，实际执行由系统安排。仍需账号、配对、网络和设备条件满足；这不表示已经续签成功。"
        case .failed(let issue): return issue.guidance
        }
    }
}

@MainActor
protocol RenewalSystemAccess {
    var backgroundRefreshStatus: UIBackgroundRefreshStatus { get }
    func notificationAuthorization() async -> UNAuthorizationStatus
    func requestNotifications() async -> Bool
    func cancelRequest(identifier: String)
    func submit(_ request: BGProcessingTaskRequest) throws
}

@MainActor
final class SystemRenewalAccess: RenewalSystemAccess {
    var backgroundRefreshStatus: UIBackgroundRefreshStatus { UIApplication.shared.backgroundRefreshStatus }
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
