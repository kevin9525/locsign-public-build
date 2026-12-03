# LocSign

iOS 18 签名与定位工具的开发中项目，参考 NB 助手的核心使用流程。

**0.5.12 / build 44** 修复手动编辑坐标后地图保留旧选点标记的问题：编辑或清空经纬度时收起旧标记，有效预览后显示新位置，保留“上次设备接受”记录。CI #117 的 629 项 XCTest（含 4 项新增回归）、16 项原生测试和 18 项打包测试通过，无新增编译警告；设备 IPA 已核验。页面交互、实际定位与覆盖更新待真机验收。[验证记录](docs/spike/2026-12-02-location-coordinate-preview.md)

**0.5.11 / build 43** 修复地点搜索的过期结果：编辑或清空搜索词、再次搜索时立即收起旧列表，忽略迟到的旧请求结果。无匹配地点和搜索失败的提示显示在搜索框下方，保留定位操作反馈。CI #115 的 625 项 XCTest（含 6 项搜索回归）、16 项原生测试和 18 项打包测试通过，设备 IPA 的版本、CRC、SHA-256 和图标已复核；真实地图搜索与覆盖更新仍待真机验收。[验证记录](docs/spike/2026-12-02-location-address-search.md)

**0.5.10 / build 42** 新增“设置 → 续签 → 自动续签状态”，展示通知权限、后台刷新状态、最近后台请求结果及最早尝试时间，支持打开系统设置和失败后重新提交请求。查看和刷新状态不发起签名安装；提交成功仍由 iOS 决定执行时间。CI #111 的 619 项 XCTest、16 项原生测试和 15 项打包测试通过，设备 IPA 已校验。页面交互、通知送达和实际后台执行仍待真机验收。[验证记录](docs/spike/2026-12-01-renewal-system-status.md)

**0.5.9 / build 41** 支持从 iOS“文件”打开 IPA，进入签名主页读取应用信息，并恢复该团队记住的签名标识。支持冷启动导入、忙碌提示、取消与读取失败保护；安装仍由用户点击启动。CI #107 的 607 项 XCTest、16 项原生测试和 15 项打包测试通过，设备 IPA 已校验。系统共享菜单、文件提供方访问和实际安装仍待真机验收。[验证记录](docs/spike/2026-12-01-open-ipa-from-files.md)

**0.5.8 / build 40** 在 Apple 开发者服务拒绝当前登录（HTTP 401）时打开账号设置，可用原 Apple ID 重新登录，保留本机签名材料，再继续安装。build 39 的 Breeze 预检已在真机通过。build 40 的 596 项 XCTest、16 项原生测试和 15 项打包测试通过，新登录及 Breeze 安装仍待真机验证。[验证记录](docs/spike/2026-11-30-developer-session-reauth.md)

**0.5.7 / build 39** 修复 Breeze 3.1.0 导入时误报“归档路径不受支持”，官方原包已通过 iOS 26.2 模拟器的导入预览和自动签名预检。新增“设置 → 存储管理”，可查看原 IPA 和缓存占用，预览并清理历史文件。设备版 IPA 已校验，586 项 XCTest、16 项原生测试和 15 项打包测试通过。真机签名安装与存储页面待验收。[验证记录](docs/spike/2026-11-28-storage-management.md)

**0.5.6 / build 38** “常用地点”新增收藏管理页，支持搜索、按名称或收藏顺序浏览、导出全部收藏、导入前预览新增及重复数量。备份保留原始坐标、坐标类型和地图区域；重复保留本地记录，导入不改变当前选点或发送设备请求。CI #95 的 560 项 XCTest、16 项原生测试及 15 项打包测试全部通过，真机文件导入导出和页面交互待验收。见[收藏管理记录](docs/spike/2026-11-28-location-places-backup.md)。

**0.5.5 / build 37** 导入 IPA 后显示应用名称、版本、原标识、大小、扩展和自动签名预检结果；不支持自动签名时保留可读信息及手动证书入口。导入支持取消，失败或取消时保留旧选择；预览读取失败会清掉旧信息。预检增加实际解压大小及逐块取消检查。CI #93 的 547 项 XCTest、16 项原生测试及 15 项打包测试全部通过，设备 IPA 已校验；真机待验收。见[预览记录](docs/spike/2026-11-28-ipa-import-preview.md)。

**0.5.4 / build 36** 连接页新增一键自检，按地址、设备响应、配对文件、身份认证、文件传输服务及安装服务逐项显示结果。失败后可修改地址、导入配对、打开系统设置或查看日志；签名和定位页提供直接排查入口。自检支持取消并与其他设备操作互斥。CI #88 的 529 项 XCTest、16 项原生测试和 15 项打包测试通过，设备 IPA 已校验；真机导航、布局及网络排查待验收。见[自检记录](docs/spike/2026-11-27-connection-self-check.md)。

**0.5.3 / build 35** 定位页区分当前选点与上次设备接受的位置，换点后显示“尚未应用”；后台、断连及蜂窝切换保持持续状态未确认。签名页新增“续签详情”，展示上次确认安装、尝试时间、最早自动尝试时间和完整错误，支持进入连接检测与诊断日志。CI #86 的 512 项 XCTest、16 项原生测试和 15 项打包测试通过，设备 IPA 已校验；真机布局与覆盖更新待验收。见[状态优化记录](docs/spike/2026-11-26-location-renewal-status.md)。

**0.5.2 / build 34** 设置新增“诊断日志”，可查看、刷新并导出最近的运行记录。日志保持兼容原 `Documents/logs/app.log`，写入与读取串行执行，文件和导出内容有大小限制，查看与导出时再次脱敏。新增签名失败、定位应用/恢复及连接中断记录。CI #84：498 项 XCTest、16 项原生测试和 15 项打包测试通过，模拟器/设备构建及 IPA 校验通过；真机页面与导出尚待验收。见[诊断日志记录](docs/spike/2026-11-26-diagnostic-logs.md)。

**0.5.1 / build 33** 描述文件校验逐项记录失败原因，并容许创建时间与本机相差最多 10 分钟。CI #83 和 IPA 校验通过。2026-11-26 用户反馈“现在版本可正常使用”；未逐项确认具体安装版本及 Seal、扩展、后台续签等全部场景。

**0.5.0 / build 32** 界面改为以自签和定位为主：底部只有"签名""定位""设置"三个标签。签名页依次是准备清单、选择 IPA 并一键签名安装、分步进度和已签名 App 列表（含 LocSign 自身，到期前一键续签）；定位页以地图和底部"应用定位 / 恢复真实"为主，常用地点以卡片显示，坐标类型、手动输入、连接方式收进"高级"。证书管理、连接检测、续签开关等移到设置。见[界面记录](docs/spike/2026-11-22-ui-focus.md)。

**0.4.12 / build 31** 新增 Apple ID 证书管理（参考 NB 全能助手）：在 App 页"Apple ID → 证书与 App ID 管理"中查看开发证书、App ID 与描述文件、已注册设备，估算免费账号 7 天内剩余的 App ID 额度，并可单独撤销证书。撤销前会重新核对 Apple 的证书列表，有变化就停止；LocSign 不会删除 App ID、描述文件或设备。尚待 CI 与真机核对，见[证书管理记录](docs/spike/2026-11-22-certificate-management.md)。

同版本定位页新增"收藏与最近使用"：收藏常用地点，自动保留最近 20 次成功应用的地点；点选只填入坐标，点"应用定位"后才发送到设备。见[定位收藏记录](docs/spike/2026-11-22-location-places.md)。

**0.4.11 / build 30** M3 打磨：新增 App 图标（蓝青渐变底、白色定位针加对勾），CI 在打包后校验 IPA 内含编译后的图标资源与 `CFBundleIconName`。覆盖更新方式与 0.4.10 相同：在 App 页顶部"LocSign 自身"选择"更换 LocSign IPA 并更新"，使用原 Apple ID 和当前应用标识，不要先卸载。图标显示与版本号仍待真机核对，见[图标记录](docs/spike/2026-11-22-app-icon.md)。

同版本起，Apple ID 自动申请支持带扩展的 IPA（小组件、分享、通知等，位于 `PlugIns`，最多 9 个）。每个扩展单独注册应用标识并申请描述文件；免费账号每 7 天最多注册 10 个应用标识，带扩展的 App 会多占额度。App 的有效期按主 App 与扩展中最早到期的计算。Watch App、嵌套扩展及手动证书签名带扩展的 IPA 仍不支持。详见[扩展支持记录](docs/spike/2026-11-22-app-extensions.md)。

0.4.3–0.4.10 期间增加了无 Wi-Fi 辅助定位（实验）、定位连接方式记忆、LocSign 自身到期提醒与手动自身续签、权限查询兼容、App Groups/额外内存授权支持、续签时的证书撤销确认，以及自身覆盖安装断开时的"待核验"状态。逐版说明见 `tools/devlog.md` 与 `docs/spike/` 下 11-17 至 11-20 的记录。

**0.4.2 / build 21** 修复大陆地址搜索选点的坐标偏移：大陆地图坐标在发送给设备前自动转换为 GPS 坐标，地图保留原选点；手动输入可明确选择 WGS-84 或 GCJ-02。坐标类型随选点保存，重复应用或重开后不会重复转换。港澳台及海外搜索使用 WGS-84；地图选点区域可手动选择。

用户已确认 0.4.1 可以定位，并确认手动转换后原先约 704 米的偏差基本消除。0.4.2 通过[CI](https://github.com/kevin9525/locsign-public-build/actions/runs/42945086554)：381 项 XCTest、16 项 Rust 测试、8 项构建工具测试，模拟器/设备构建及 IPA 打包成功。自动转换版仍需在 iPhone 上重新搜索并选中结果进行真机核对。旧版保存的无类型坐标保留原来的 GPS 含义。实现与复测见[坐标系纠偏记录](docs/spike/2026-11-11-location-coordinate-systems.md)。

**0.4.1 / build 20** 修复虚拟定位读取已有精简配对文件时的错误码 13。安装使用的五项配对字段现在可直接复用：从原认证连接取得并校验设备证书，再在内存中转换为定位库所需格式，无需重新导入配对文件。定位库同时核验设备证书与 TLS 握手签名；文件解析错误不再误导为 VPN 问题。

371 项 XCTest、16 项原生测试、8 项构建工具测试、模拟器/设备构建及 IPA 打包步骤通过[CI](https://github.com/kevin9525/locsign-public-build/actions/runs/42939673036)，最终未签名 IPA 已核验。完整真机定位仍需应用/恢复后检查实际位置。诊断、修复和复测见[配对文件兼容记录](docs/spike/2026-11-11-location-pairing-compatibility.md)。

**0.4.0 / build 19** 增加 App 管理、到期前自动续签和固定点虚拟定位。新版安装会保留受保护的原 IPA；已安装 App 可从设备读取，旧版安装的 App 需选择原 IPA 再安装一次才能纳入续签管理。续签沿用原账号、团队、设备和签名标识，必须取得更晚到期的有效材料，只有设备确认安装完成才更新有效期。

自动续签默认提前 48 小时，失败后至少间隔 6 小时重试；系统安排后台机会，打开 App 时补做。可逐个或全部关闭，并开启失败通知。登录失效、证书撤销确认或设备变更需用户处理。LocSign 自身只允许手动续签，替换后需重新启动核对新描述文件；不会在后台自动退出自己。

定位支持地图选点、地址搜索、经纬度输入、应用和恢复。需要开发者模式、匹配的配对文件和 LocalDevVPN；首次准备向 Apple 请求开发者镜像个性化。使用固定版本 idevice 的 CoreDevice/RSD/DVT 接口，并保持定位连接；系统挂起后不能保证持续生效。该版本的 361 项 XCTest、6 项原生 FFI 行为测试、7 项打包工具测试、模拟器/设备构建及 IPA 打包均通过[CI](https://github.com/kevin9525/locsign-public-build/actions/runs/42782991598)。最终 IPA 的版本、arm64 架构、原应用标识、后台声明、开发者镜像校验值及 CRC 已核验。定位设置/恢复和系统后台调度仍需真机验收，不能把地图上的标记视为设备已修改位置。

上一稳定版本 **0.3.2 / build 18** 修复创建描述文件始终使用固定名称的问题：仍优先复用有效材料，确实需要创建时生成新的描述文件显示名称，保持应用标识、证书及设备关联不变。P00 增加固定的 Apple 错误代码和脱敏关键词，便于区分其他创建拒绝；不会自动删除 profile。用户在 0.3.1 仍遇到 P00 / HTTP 409，实际原因尚未取得，用户于 2026-11-10 确认安装完成，本轮未单独确认启动。调查和验证见[描述文件名称与 P00 证据](docs/spike/2026-11-10-profile-names.md)。

0.3.2 的 289 项 XCTest、4 项打包测试、模拟器/设备构建与 IPA 打包已通过[CI](https://github.com/kevin9525/locsign-public-build/actions/runs/42753288189)，最终 IPA 版本、应用标识、资源和 CRC 已核验。

保留 0.3.1 的一次明确重名重试、创建冲突后的严格验证复用及 P00–P07 分类。0.3.1 的 283 项 XCTest、4 项打包测试、模拟器/设备构建及 IPA 打包通过[CI](https://github.com/kevin9525/locsign-public-build/actions/runs/42742731948)，但用户后续真机仍失败，不能视为此次问题已解决。

继续提供 0.3.0 的一键安装：首次保存 Apple ID、团队、配对文件和设备地址，以后选择 IPA 并点“一键安装”，自动验证设备、复用有效材料（缺少或过期时申请）、签名及安装。签名标识按原应用与团队记住；本地 VPN 仍需自行开启。手动 P12 / PEM 和描述文件导入移到高级选项，连接页保留为排障工具。首次升级需重新导入一次配对文件，因为旧版只保存在内存；使用过个人签名标识的应用，第一次请在账号设置中选择与之前相同的标识。

一键流程的 268 项 XCTest、4 项打包测试、模拟器/设备构建及 IPA 打包已通过[CI](https://github.com/kevin9525/locsign-public-build/actions/runs/42590467632)。最终 IPA 已核验版本、应用标识、必需资源和 CRC。详细证据见[一键安装](docs/spike/2026-11-09-one-click-install.md)。新流程尚待真机复测；下文的真机通过记录属于 0.2.9。

0.2.9 / build 15 修复安装时的 `0xe8008017` 资源签名错误：描述文件在生成资源清单前写入，签名后只检查、不再补写文件。手机上的失败 IPA 已确认仅 `embedded.mobileprovision` 未进入签名清单，其余 77 项资源哈希匹配。固定版本 Zsign 以本地源码纳入一处条件补丁，详细证据见[资源签名修复](docs/spike/2026-11-09-signing-resource-seal.md)。更新后必须重新签名；旧的签名产物不会自动修复。

继续保留 0.2.8 的网络安装心跳：文件操作前完成首次应答，安装期间持续保活，结束时关闭连接；已知心跳失败阻止提交 Install。原 TLS 证书校验和服务顺序保持不变。0.2.8 真机重现已走通上传和提交安装，随后遇到上述资源校验错误；0.2.9 交付后，用户于 2026-11-09 确认 Feather 安装成功且能正常打开。对照证据见[安装心跳修复](docs/spike/2026-11-09-install-heartbeat.md)。

继续保留 0.2.6 的 C03 证书内容恢复、PEM/DER/Base64 支持、C01–C09 诊断、可选个人签名标识、Apple ID 登录、材料复用、手动导入和签名导出。申请结果不确定时保存私钥，重试只查询匹配证书，不重复提交 CSR；只有明确的申请拒绝才允许再次申请。查询不到匹配证书时会停止，不保证恢复成功。个人标识在同一团队与原 App 下固定，新标识作为独立应用安装。证书撤销必须确认精确列表；不会自动删除 profile 或修改 capability。详见[缺失证书内容恢复](docs/spike/2026-11-07-missing-certificate-content.md)。

自动申请当前接受无扩展/嵌套 App、未加密的单一 arm64 IPA；FAT 主程序、DER entitlement 与额外 capability 暂不支持。0.2.9 的 250 项 XCTest、4 项打包测试、模拟器/设备构建和 IPA 打包已通过[CI](https://github.com/kevin9525/locsign-public-build/actions/runs/42571719945)，最终 IPA 的版本、原应用标识、必需资源和 CRC 已核验。两条真实签名回归用例在修复前复现缺少描述文件资源项，修复后通过，包括主程序对资源清单的签名校验。用户于 2026-11-09 确认 Feather 安装成功且能正常打开，本次签名安装流程通过[真机验收](docs/apple-id-acceptance.md)；该结果不代表所有 IPA 均兼容。Apple ID 登录及配对已由用户确认成功；C03 恢复是否成功需按实际签名材料来源单独确认。0.2.9 尚未接入全局定位。

Anisette 默认地址为 `https://mac-ani.jkcoxson.com`。使用前需同意 UUID、ADI 握手消息/ADI blob 和来源 IP 披露；可换地址或关闭；已有材料可在重新校验后本机签名，无需访问提供方或 Apple。密码仅用于本次 Apple 登录，会话和私钥保存到本机专用 Keychain。覆盖更新保留资料；明确退出清除该账号资料和当前自动签名产物。

## 构建

需要 macOS、Xcode、XcodeGen。GitHub Actions 自动执行模拟器测试、设备构建并上传 `LocSign-ipa` 和 `LocSign-diagnostics`。

```sh
brew install xcodegen
python3 .ci/build-idevice.py
xcodegen generate
xcodebuild test -project LocSign.xcodeproj -scheme LocSign \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -parallel-testing-enabled NO -resultBundlePath build/TestResults.xcresult \
  -derivedDataPath build
xcodebuild build -project LocSign.xcodeproj -scheme LocSign \
  -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO -derivedDataPath build
python3 .ci/make-ipa.py
python3 .ci/ipa-checksum.py build/LocSign.ipa
```

解压含校验文件的 `LocSign-ipa` 构建产物后，打开 `LocSign.ipa.sha256`，第一行是包内版本和构建号。在解压目录运行 `shasum -a 256 -c LocSign.ipa.sha256`（macOS）或 `sha256sum -c LocSign.ipa.sha256`（Linux），显示 `LocSign.ipa: OK` 表示文件与记录一致。Windows PowerShell 可运行 `Get-FileHash .\LocSign.ipa -Algorithm SHA256`，将结果与校验文件第二行的哈希比较。

生成的是未签名 IPA，需要使用自己的 Apple ID 经 Sideloadly 等工具安装，不能直接点击安装。

## 本地辅助测试

```sh
python -m unittest discover -s Tests/BuildTools -v
```

测试打包逻辑，与 XCTest、真实安装验收是不同层次。

## 设备验收

### 一键安装

1. 更新 LocSign 自身时，沿用原 Apple ID、团队和应用标识覆盖安装。重新打开后，在“设置 → 关于 → 版本”核对版本号和构建号。
2. 首次使用时，在“签名 → 准备 → 设备配对文件”导入这台手机的配对 plist，设备地址默认 `10.7.0.1`。点同一区域的“Apple ID”登录、确认提供方并选择团队，按提示输入验证码。
3. 开启 LocalDevVPN，保持手机解锁。在“签名 → 安装 App”点“选择 IPA 文件”，核对应用预览后点“签名并安装”。
4. 已使用个人签名标识的应用，首次升级请选择原团队和同一标识（原固定生成标识可重新生成），以后自动记住。新标识会作为独立应用安装。
5. 如需登录或确认撤销证书，会出现相应页面。只有明确确认列表后才撤销证书；拒绝则停止。
6. 安装失败时保留签名 IPA，可以导出或点“安装此签名文件”重试；不会自动重放安装请求。取消提交后的安装可能仍由设备完成。
7. 连接出错时，打开“签名 → 准备 → 连接自检”。使用自己的证书和描述文件时，展开签名页的“高级：使用自己的证书和描述文件”。

配对记录保存在应用私有 Application Support 中，使用完整文件保护且排除备份；密码不保存，会话及签名私钥仍在专用 Keychain。退出账号清除账号资料，设备配对可单独清除。签名标识属于应用/团队的更新设置，保留以避免后续更新换成另一个 App。

Apple ID 自动签名支持单个未加密的 arm64 主 App，以及主 App 的 `PlugIns` 目录下最多 9 个直接扩展。每个扩展都需要独立的 App ID 和描述文件。手动证书签名适用于无扩展的 IPA。缓存只复用匹配应用、团队和设备且重新校验有效的材料。切换应用时会申请相应描述文件，开发证书仍由已有流程复用。免费描述文件通常约 7 天，以实际验证结果为准。固定点定位入口与首次使用条件见本文开头及设备验收记录。

详细接手记录：[docs/spike/2026-11-05-takeover-status.md](docs/spike/2026-11-05-takeover-status.md)。

本轮安装实现、CI 证据及真机步骤：[docs/spike/2026-11-05-install-validation.md](docs/spike/2026-11-05-install-validation.md)。

0.1.3 配对证书兼容修复与失败/成功测试证据：[docs/spike/2026-11-05-pairing-tls-subject-fix.md](docs/spike/2026-11-05-pairing-tls-subject-fix.md)。

0.1.4 真实证书对照、无 AKI 链构建修复和回归证据：[docs/spike/2026-11-06-pairing-chain-fix.md](docs/spike/2026-11-06-pairing-chain-fix.md)。

0.2.1 Feather 签名填充兼容修复和回归证据：[docs/spike/2026-11-07-feather-preflight-fix.md](docs/spike/2026-11-07-feather-preflight-fix.md)。

0.2.2 开发者服务错误诊断修复和复测步骤：[docs/spike/2026-11-07-developer-services-errors.md](docs/spike/2026-11-07-developer-services-errors.md)。

0.2.3 可选个人签名标识、注册错误分类和复测步骤：[docs/spike/2026-11-07-personal-signing-identifier.md](docs/spike/2026-11-07-personal-signing-identifier.md)。
