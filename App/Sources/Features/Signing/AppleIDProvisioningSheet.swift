import SwiftUI

struct AppleIDProvisioningSheet: View {
    @ObservedObject var account: AppleIDProvisioningModel
    @ObservedObject var signing: SigningViewModel
    var continueInstallation: (() -> Void)? = nil
    var cancelInstallation: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var operation: Task<Void, Never>?
    @State private var showingManualLogin = false

    private var busy: Bool { operation != nil || account.isBusy || signing.busy }

    var body: some View {
        NavigationStack {
            Form {
                Section("Anisette 提供方") {
                    Toggle("启用自动申请", isOn: $account.providerEnabled)
                    TextField("HTTPS 提供方地址", text: $account.endpoint)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Text("此提供方接收本地 UUID、ADI 注册握手消息和 ADI blob，并可看到来源 IP。Apple ID、密码、Xcode token、配对记录及签名私钥不会发送给该提供方。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Toggle("我同意使用此地址的服务", isOn: $account.providerAccepted)
                        .disabled(!account.providerEnabled)
                    Text("可以替换提供方或关闭自动申请；本机有效材料及手动 P12 / PEM 导入仍可使用。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .disabled(busy)
                if let identity = account.account {
                    Section("Apple ID 与团队") {
                        LabeledContent("账号", value: identity.appleID)
                        Picker("免费 iOS 团队", selection: $account.teamID) {
                            Text("请选择团队").tag("")
                            ForEach(identity.teams) { team in
                                Text("\(team.name)（\(team.id)）").tag(team.id)
                            }
                        }.disabled(busy)
                        if account.requiresLogin || showingManualLogin {
                            loginFields
                        } else {
                            Button("重新登录 Apple ID") {
                                account.appleID = identity.appleID
                                showingManualLogin = true
                            }.disabled(busy)
                        }
                        NavigationLink("证书与 App ID 管理") { DeveloperAccountView(account: account, blocked: busy) }
                            .disabled(busy || account.teamID.isEmpty || account.requiresLogin)
                        Button("退出并清除本机账号资料", role: .destructive) {
                            start { signing.clearProvisioningOutput(); await account.logout() }
                        }.disabled(busy)
                        Text("此操作会清除本应用保存的该账号会话、ADI、签名材料及当前签名产物；已导出的副本需自行管理。重新申请可能需要撤销旧证书。iOS 卸载应用不保证清除 Keychain。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("设备与签名") {
                        LabeledContent("IPA", value: signing.ipaName)
                        if let profile = signing.selfRenewalProfile {
                            LabeledContent("自身签名标识", value: profile.bundleID)
                            Text("自身续签沿用当前应用标识和团队，安装期间 LocSign 会退出。")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                        Toggle("使用个人签名标识", isOn: $signing.usesPersonalBundleID).disabled(busy)
                        if signing.usesPersonalBundleID {
                            TextField("个人签名标识", text: $signing.personalBundleID)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(busy)
                            Button("生成此团队的固定标识") {
                                start { await signing.suggestPersonalIdentifier(teamID: account.teamID) }
                            }.disabled(busy || account.teamID.isEmpty || signing.ipaName == "未选择")
                            Text("新标识会作为独立应用安装，不继承原应用数据。后续更新请保持此标识一致；原 IPA 不会被修改。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        }
                        LabeledContent("配对文件", value: signing.pairingName)
                        TextField("本地 VPN 设备 IP", text: $signing.deviceHost)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(busy)
                        Text("安装时会自动验证配对设备，并优先复用本机有效材料。无需手动检测或导入描述文件。")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("支持未加密的单一 arm64 App 及其 PlugIns 中的扩展（不含 Watch App 与嵌套扩展）。每个扩展需要单独的应用标识，免费账号每 7 天最多注册 10 个。默认保留原 Bundle ID；原标识不可用时可选用个人签名标识，扩展随之改用同一前缀。免费描述文件通常约 7 天，实际到期日以 Apple 返回并验证的材料中最早的为准。")
                            .font(.footnote).foregroundStyle(.secondary)

                    }
                } else {
                    Section("登录 Apple ID") { loginFields }
                }
                if account.awaitingCode {
                    Section("Apple 二次验证") {
                        Text("输入 Apple 提供的六位验证码。验证失败后可重新输入密码登录。")
                        TextField("六位验证码", text: $account.code).keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                        Button("提交验证码") { account.submitCode() }.disabled(account.code.count != 6)
                    }
                }
                if !account.revocations.isEmpty {
                    Section("确认撤销以下开发证书") {
                        Text("撤销会影响使用这些证书签名的其他 App，也可能影响当前 LocSign。确认后将重新核对远端列表；发生变化会停止。")
                            .foregroundStyle(.red)
                        ForEach(account.revocations) { certificate in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(certificate.name).font(.headline)
                                Text("ID：\(certificate.id)")
                                Text("序列号：\(certificate.serialNumber)")
                                Text(certificate.expiry, format: .dateTime.year().month().day().hour().minute())
                            }.font(.footnote).textSelection(.enabled)
                        }
                        Button("保留证书并取消", role: .cancel) { account.resolveRevocation(false) }
                        Button("撤销列表中的全部证书", role: .destructive) { account.resolveRevocation(true) }
                    }
                }
                if let continueInstallation {
                    Section {
                        Button("保存并继续安装", action: continueInstallation)
                            .disabled(busy || account.account == nil || account.teamID.isEmpty || account.requiresLogin || showingManualLogin || !account.providerAccepted || !account.providerEnabled)
                    }
                }
                if busy {
                    Section {
                        HStack { ProgressView(); Text(signing.isPreparingIdentifier ? "正在检查 IPA 并生成标识…" : signing.isProvisioning ? "正在获取材料并签名…" : "正在处理…") }
                        Text("取消会停止本机后续操作，Apple 已完成的注册或撤销无法回滚。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let error = account.error ?? signing.error {
                    Section { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                }
                Section {
                    LabeledContent("LocSign 版本", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")（\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")）")
                    NavigationLink("第三方许可") { ThirdPartyLicensesView() }
                }
            }
            .navigationTitle("Apple ID 与签名设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(busy ? "取消" : "完成") {
                        if signing.isOneClickInstalling {
                            cancelInstallation?()
                            dismiss()
                        } else if operation != nil || account.isBusy {
                            operation?.cancel()
                            Task { await account.cancel(); dismiss() }
                        } else { dismiss() }
                    }
                }
            }
            .interactiveDismissDisabled(busy)
            .task { await account.restore() }
            .onChange(of: account.endpoint) { _, _ in Task { await account.changeProvider(); await account.restore() } }
            .onChange(of: account.providerEnabled) { _, _ in Task { await account.restore() } }
            .onChange(of: account.providerAccepted) { _, accepted in if accepted { Task { await account.restore() } } }
            .onChange(of: signing.usesPersonalBundleID) { _, enabled in
                if enabled && signing.personalBundleID.isEmpty {
                    start { await signing.suggestPersonalIdentifier(teamID: account.teamID) }
                }
            }
            .onDisappear {
                if operation != nil {
                    operation?.cancel()
                    Task { await account.cancel() }
                }
                account.password = ""; account.code = ""
            }
        }
    }

    @ViewBuilder private var loginFields: some View {
        TextField("Apple ID", text: $account.appleID)
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress)
            .disabled(busy)
        SecureField("密码", text: $account.password).disabled(busy)
        Button("登录") {
            start {
                await account.logIn()
                if account.error == nil && !account.requiresLogin { showingManualLogin = false }
            }
        }.disabled(busy || !account.providerEnabled || !account.providerAccepted ||
                   account.appleID.isEmpty || account.password.isEmpty)
        Text("密码仅用于本次 Apple 登录。重新登录会保留本机签名材料。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func start(_ action: @escaping @MainActor () async -> Void) {
        guard operation == nil else { return }
        operation = Task { await action(); operation = nil }
    }
}
