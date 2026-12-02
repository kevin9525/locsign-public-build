import SwiftUI
import UIKit
import UserNotifications

struct RenewalSystemStatusView: View {
    @ObservedObject var background: RenewalBackgroundService
    @ObservedObject var renewal: AppRenewalCoordinator
    @Environment(\.openURL) private var openURL
    @State private var requestingNotifications = false

    var body: some View {
        List {
            Section {
                LabeledContent("通知权限", value: notificationTitle)
                Text(notificationGuidance).font(.footnote).foregroundStyle(.secondary)
                if background.notificationAuthorization == .notDetermined {
                    Button("允许续签通知") {
                        requestingNotifications = true
                        Task {
                            _ = await background.requestNotifications()
                            requestingNotifications = false
                        }
                    }
                    .disabled(requestingNotifications || background.isRefreshingStatus)
                }
                LabeledContent("后台 App 刷新", value: refreshTitle)
                Text(refreshGuidance).font(.footnote).foregroundStyle(.secondary)
                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } header: { Text("系统权限") } footer: {
                Text("通知权限用于到期提醒和续签失败提示，不能保证后台续签执行。系统后台刷新状态可能受低电量模式或设备限制影响。")
            }

            Section {
                LabeledContent("自动续签", value: renewal.enabled ? "已开启" : "已关闭")
                Text(background.scheduleState.title).font(.headline)
                Text(background.scheduleState.guidance).font(.footnote).foregroundStyle(.secondary)
                if let date = background.scheduleState.earliestAttempt {
                    dateRow("请求的最早尝试时间", date)
                }
                if let checked = background.lastScheduleCheck { dateRow("上次调度检查", checked) }
                if case .failed = background.scheduleState, renewal.enabled {
                    Button("重新提交后台请求") {
                        background.schedule()
                        Task { await background.refreshSystemStatus() }
                    }
                }
            } header: { Text("最近一次后台调度") } footer: {
                Text("显示本次运行中最近的调度结果。最早尝试时间不是保证执行时间；iOS 可能推迟或不执行。打开 LocSign 时会补做检查，也可在签名页手动续签。LocSign 自身始终需手动续签。")
            }

            Section {
                Button {
                    Task { await background.refreshSystemStatus() }
                } label: {
                    HStack {
                        Text(background.isRefreshingStatus ? "正在刷新状态…" : "刷新状态")
                        if background.isRefreshingStatus { Spacer(); ProgressView() }
                    }
                }
                .disabled(background.isRefreshingStatus || requestingNotifications)
                NavigationLink("诊断日志") { DiagnosticLogsView() }
            } footer: {
                Text("刷新仅查询系统权限。重新提交仅请求后台调度，不会立即签名或安装。")
            }
        }
        .navigationTitle("自动续签状态")
        .navigationBarTitleDisplayMode(.inline)
        .task { await background.refreshSystemStatus() }
    }

    private var notificationTitle: String {
        guard let status = background.notificationAuthorization else { return "尚未读取" }
        switch status {
        case .notDetermined: return "尚未授权"
        case .denied: return "未允许"
        case .authorized: return "已允许"
        case .provisional: return "已允许静默通知"
        case .ephemeral: return "已临时允许"
        @unknown default: return "未知状态"
        }
    }

    private var notificationGuidance: String {
        guard let status = background.notificationAuthorization else { return "打开本页或点击刷新，读取当前系统设置。" }
        switch status {
        case .notDetermined: return "点击“允许续签通知”后，iOS 会询问是否授权。"
        case .denied: return "请在系统设置中允许 LocSign 通知，才能接收到期提醒和续签失败提示。"
        case .authorized: return "系统已授权通知；提醒仍需对应开关开启，横幅和声音以系统设置为准。"
        case .provisional: return "通知通常静默送达。如需横幅或声音，请在系统设置中调整。"
        case .ephemeral: return "当前授权有时间限制，请留意系统通知设置。"
        @unknown default: return "请在系统设置中检查 LocSign 通知权限。"
        }
    }

    private var refreshTitle: String {
        guard let status = background.backgroundRefreshStatus else { return "尚未读取" }
        switch status {
        case .available: return "系统允许"
        case .denied: return "当前不可用"
        case .restricted: return "受系统限制"
        @unknown default: return "未知状态"
        }
    }

    private var refreshGuidance: String {
        guard let status = background.backgroundRefreshStatus else { return "返回应用时会重新查询系统状态。" }
        switch status {
        case .available: return "系统允许后台刷新，具体执行时间仍由 iOS 安排。"
        case .denied: return "检查“设置 → 通用 → 后台 App 刷新”、LocSign 的开关和低电量模式。"
        case .restricted: return "设备策略或系统限制阻止后台刷新；可打开 LocSign 手动续签。"
        @unknown default: return "无法识别此系统状态，请到 iOS 设置中检查。"
        }
    }

    private func dateRow(_ title: String, _ date: Date) -> some View {
        LabeledContent(title) { Text(date, format: .dateTime.year().month().day().hour().minute()) }
    }
}
