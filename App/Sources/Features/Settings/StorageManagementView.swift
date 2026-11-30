import SwiftUI

struct StorageManagementView: View {
    @ObservedObject var model: StorageManagementModel
    let operationInProgress: Bool
    @State private var preview: StorageCleanupPreview?
    @State private var confirming = false
    @State private var message: String?
    @State private var cleanupTask: Task<Void, Never>?

    var body: some View {
        List {
            if let snapshot = model.snapshot {
                Section {
                    LabeledContent("续签使用的原 IPA", value: size(snapshot.retainedBytes))
                    LabeledContent("导入副本", value: size(snapshot.importedBytes))
                    LabeledContent("签名缓存", value: size(snapshot.signedBytes))
                    LabeledContent("已确认无引用的原 IPA", value: size(snapshot.orphanBytes))
                } header: { Text("文件大小") } footer: {
                    Text("仅统计可识别的 IPA 文件。多个记录共用的原 IPA 只计一次。")
                }
                Section("各 App 的续签文件") {
                    if snapshot.apps.isEmpty { Text("没有可显示的续签记录").foregroundStyle(.secondary) }
                    ForEach(snapshot.apps) { app in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(app.name).font(.headline)
                            if let source = app.source { LabeledContent("已确认", value: description(source)) }
                            if let pending = app.pending { LabeledContent("待确认安装", value: description(pending)) }
                            if app.source == nil && app.pending == nil { Text("尚未保存原 IPA").foregroundStyle(.secondary) }
                        }
                    }
                }
                Section {
                    ForEach(snapshot.warnings, id: \.self) { Text($0).foregroundStyle(.secondary) }
                    LabeledContent("可清理", value: "\(snapshot.cleanup.count) 个文件 · \(size(snapshot.cleanup.bytes))")
                    Button("清理历史文件", role: .destructive) {
                        preview = snapshot.cleanup
                        confirming = true
                    }
                    .disabled(model.busy || operationInProgress || snapshot.cleanup.count == 0)
                    if operationInProgress && !model.busy {
                        Text("当前操作完成后即可清理。").foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("仅清理本次启动前留下且已确认无引用的文件。本次使用的文件、续签所需原 IPA 和未知目录会保留。")
                }
            }
            if model.busy { ProgressView("正在处理存储文件…") }
            if let message { Section { Text(message).textSelection(.enabled) } }
        }
        .navigationTitle("存储管理")
        .toolbar {
            Button("刷新") { Task { await refresh() } }.disabled(model.busy)
        }
        .task { await refresh() }
        .onDisappear { cleanupTask?.cancel() }
        .alert("清理这些历史文件？", isPresented: $confirming, presenting: preview) { candidate in
            Button("取消", role: .cancel) {}
            Button("确认清理", role: .destructive) {
                message = nil
                cleanupTask = Task {
                    defer { cleanupTask = nil }
                    do {
                        let result = try await model.clean(candidate)
                        message = "已删除 \(result.removedCount) 个文件（\(size(result.removedBytes))），跳过 \(result.skippedCount) 个，失败 \(result.failedCount) 个。"
                    } catch is CancellationError {} catch { message = error.localizedDescription }
                }
            }
        } message: { candidate in
            Text("本次预览共 \(candidate.count) 个文件，合计 \(size(candidate.bytes))。确认时会重新核对续签引用及文件是否已更改。")
        }
    }

    private func refresh() async {
        do { try await model.refresh() }
        catch is CancellationError {} catch { message = error.localizedDescription }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func description(_ usage: StorageFileUsage) -> String {
        switch usage {
        case .available(let bytes): return size(bytes)
        case .missing: return "文件缺失"
        case .unavailable: return "无法读取"
        }
    }
}
