# KikuMeet 日语朝会助手 · v0.2.0 开发版

**develop 分支 v0.2.0 (4)：新增会议模式、回答锁定、术语提示和实验性临时中文。新版尚待 Xcode 构建及真机验收；下文的旧构建记录只适用于 v0.1.x。**

开发版操作与验收见 [v0.2 开发记录](Docs/V02_DEVELOPMENT.md)。默认 Bundle ID 不变，内部工程及 IPA 文件名仍为 Asakai。

**日语快速出字在 v0.1.0 (3) 中提供**，对应提交 `6690136`。[第 5 次构建](https://github.com/Xleia/Meet_Assistant/actions/runs/51749084752)已通过模拟器测试，首次真机打包未获分配运行器。现有构建号 2 不含快速出字功能。

上一个已验证的真机安装包为 v0.1.0 (2)，对应提交 `3c06965`。从 [第 4 次构建](https://github.com/Xleia/Meet_Assistant/actions/runs/51744120456) 下载 [Asakai-unsigned](https://github.com/Xleia/Meet_Assistant/actions/runs/51744120456/artifacts/17832264382)，只解压外层 ZIP，按 [第 5 节](#5-在-iphone-文件-app-中找到-ipa并用-sidestore-重签) 用 SideStore 重签。启动后先按 [真机验收清单](Docs/DEVICE_CHECKLIST.md) 做 D01–D04。产物保留 7 天。

面向 iPhone 15 Pro Max、Windows 11 和 VS Code。首版仅处理自己朗读、播放的日语练习或已经明确获准的音源。没有 Teams 客户端集成、没有客户电脑安装步骤、没有云端 AI、API Key 或服务器。请遵守组织安全政策及会议参与者的授权；客户会议内容不得默认视为已获准。

## 1. 交付内容与当前状态

| 项目 | 状态 |
|---|---|
| SwiftUI 界面、音源测试、识别、翻译与选句 | 通过 Xcode 编译，实际效果待真机验证 |
| iOS App target、XCTest target、共享 Scheme | Xcode 26.6 在 iOS 26.5 模拟器运行测试 |
| Swift 核心单元测试 | macOS 的 SwiftPM 和 iOS 模拟器各通过 15 项 |
| iOS 专用测试 | 模拟器另通过 5 项，共 20 项，覆盖快速出字配置、双声道电平、连续降采样、资源准备关闭和失败后重试 |
| iPhoneOS arm64 Release | 已生成未签名 IPA，已校验 SHA-256、平台、包结构和签名状态 |
| Mach-O 校验模拟测试 | Python 6 项通过 |
| SideStore 安装、离线语言资源、麦克风和 USB 输入 | 待真机验收 |

详见 [构建与测试记录](Docs/BUILD_RECORD.md)、[官方 API 核对](Docs/API_NOTES.md)、[设计及限制](Docs/ARCHITECTURE.md) 和 [真机验收表](Docs/DEVICE_CHECKLIST.md)。`Docs/Logs/` 保存初始 Linux 检查记录，Xcode 日志与 IPA 由 GitHub Actions 单独提供。

## 2. Windows 第一次准备

1. 在个人 Windows 11 安装 [Git for Windows](https://git-scm.com/download/win) 和 [VS Code](https://code.visualstudio.com/)。Windows 不需要 Xcode；可选安装 Python 3 和 WSL Swift 用于核心测试。
2. 解压 `Asakai-source.zip`，打开里面的 `Asakai` 文件夹（其内直接包含 `Asakai.xcodeproj`、`.github` 和此 README）。在资源管理器启用显示隐藏项目，确保 `.github/workflows/ios_build.yml` 没有漏掉。
3. iPhone：设置 → 通用 → 关于本机，确认 iOS 版本至少 26.0。低于 26 无法安装本工程产出的 App；不要只改部署版本绕过。Apple Intelligence 是否已启用、是否支持日语、翻译资源是否装好，由 App 实际检查。Apple Intelligence 非字幕/固定句库的必要条件。
4. 在 [GitHub 新建仓库](https://github.com/new) 前，先确认个人账号及预算。[Actions 计费说明](https://docs.github.com/en/billing/concepts/product-billing/github-actions) 列出了当前 GitHub Free 私有仓库每月 2,000 包含分钟及 500 MB 包含产物存储（不代表 2,000 实际 macOS 分钟；不同 runner 消耗/费率不同，政策可能改变）。在 GitHub Settings → Billing and licensing/usage 和 Budgets 中检查余额、存储、macOS 计费及超额支出限制；如无法确认不收费，先不要运行。不要选 xlarge/large runner。

首次从源码 ZIP 搭建独立仓库时才需要第 3 节。已经从 GitHub 克隆的工作区可跳过。

## 3. 创建私有仓库并上传源码

在 GitHub 创建 `Asakai` 私有（Private）空仓库，不要选择初始化 README、.gitignore 或 License。不要上传客户文件、会议文本、配对文件、Apple 凭证或证书。若已存在仓库，先检出并备份，切勿直接覆盖或 force push。

打开 VS Code → File → Open Folder → 解压后的 `Asakai`。菜单 Terminal → New Terminal，选择 PowerShell。执行（替换 `YOUR_USERNAME` 为你自己的 GitHub 用户名）：

```powershell
git init -b main
git add .
git status --short
git diff --cached --stat
git commit -m "Initial Asakai iOS source"
git remote add origin https://github.com/YOUR_USERNAME/Asakai.git
git push -u origin main
```

Git 首次提交若提示身份未设置，使用自己的 GitHub 提交昵称和 noreply 邮箱（可在 GitHub Settings → Emails 查看）；不要把密码写进命令或源代码。推送时由 Git Credential Manager 在自己的浏览器完成 GitHub 登录。若远程已有提交，停止并检查，避免覆盖。`.gitignore` 已排除常见构建缓存和签名文件，但仍必须检查暂存文件。

默认 Bundle ID 是 `com.asakai.practice`，在 `Config/Base.xcconfig` 修改，或通过 Actions 输入覆盖。首次选择一个自己的固定 ID（例如 `com.yourname.asakai`，仅示例），以后更新始终保持同一个 ID。SideStore 可能根据账户重写实际签名标识；不需要在工程中写 Team ID。测试 target 的 ID 自动加 `.tests`，不进入 IPA，不占 SideStore 的 App 安装名额。

## 4. 手动运行 Actions（无需 Mac）

1. 打开自己仓库的 **Actions** 标签页。如果仓库禁用工作流，由自己在 Settings → Actions → General 检查并启用 GitHub 官方 actions。
2. 选择 **Asakai iOS build (unsigned)**，点击 **Run workflow**，选择待验证的分支，输入固定 `bundle_id`，确认再点 Run workflow。该工作流只接受 `workflow_dispatch`，push 不会自动计费构建。
3. 第一阶段 `simulator-tests`：在标准 `macos-26` arm64 runner 上明确选择 Xcode 26.6，打印 Xcode、Swift、SDK 版本，检查工程，运行 SwiftPM 测试，再用 `xcodebuild test` 测试 iOS 26 iPhone 17 Pro Max 模拟器。选择已安装的最高 26.x 运行时；不静默用其他 Xcode 大版本。
4. 第一阶段成功才启动第二阶段 `device-release`：`xcodebuild -sdk iphoneos -destination 'generic/platform=iOS' -configuration Release ARCHS=arm64 CODE_SIGNING_ALLOWED=NO`。输出真实 `Release-iphoneos/Asakai.app`。脚本检验 arm64、Mach-O 的 iOS device platform（不是 iOS Simulator）、Info.plist、签名状态，再生成 `Payload/Asakai.app` ZIP 结构的未签名 `Asakai.ipa`。不存在模拟器包改名的路径。
5. 两个阶段都绿灯后，在该运行详情页面底部 **Artifacts** 下载 `Asakai-unsigned`（GitHub 下载通常外层 ZIP）。另存 `Asakai-simulator-test-record` 和 `Asakai-device-build-record` 用于开发。若失败，展开失败 step，保存第一条 `error:` 及附近日志；第二阶段被跳过时不会有 IPA。请勿忽略错误或将别的包改名。

截至 2026-12-25，GitHub 官方 [macOS 26 arm64 软件清单](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) 列有 `/Applications/Xcode_26.6.app`、iOS 26.5 SDK 及 iPhone 17 Pro Max 模拟器；镜像是滚动更新的。若该路径被移除，先核实新清单，再修改 `Scripts/select_xcode.sh` 的固定版本，重新跑完整测试。不要跳过版本检查。两个 job 各有超时；产物保留 7 天以节省存储。Actions 官方 action 用 v7 大版本标签（仍可能更新；如需严格供应链固定，可改为审计过的完整 SHA）。

### 下载、解压和 SHA-256 核对

在 Windows 下载目录打开 PowerShell。如果浏览器在文件名后加了 `(1)` 等序号，把下方 ZIP 文件名换成本次下载的实际名称。

```powershell
# 每次使用独立目录，避免混入先前解压的文件
$dest = "Asakai-unsigned-$(Get-Date -Format yyyyMMdd-HHmmss)"
Expand-Archive -LiteralPath .\Asakai-unsigned.zip -DestinationPath $dest
Set-Location -LiteralPath $dest
Get-ChildItem -Recurse
$expected = ((Get-Content -Raw .\Asakai.ipa.sha256) -split '\s+')[0]
$actual = (Get-FileHash -Algorithm SHA256 .\Asakai.ipa).Hash
if ($expected -ne $actual) { throw 'IPA SHA-256 校验失败，请重新下载' }
$actual
Get-Content .\device-validation.txt
```

校验通过后，将输出的 SHA-256 与 [对应运行的构建记录](Docs/BUILD_RECORD.md) 比对，确认下载的构建号正确。外层 ZIP 解压后应得到 `Asakai.ipa`、`Asakai.ipa.sha256`、`device-validation.txt`。**只把 `Asakai.ipa` 导入 SideStore，保留 IPA 的原始压缩格式。** 若下载文件的实际布局不同，用 `Get-ChildItem -Recurse` 找到 IPA 所在目录再核对。

## 5. 在 iPhone 文件 App 中找到 IPA，并用 SideStore 重签

建议直接在个人 iPhone 的 Safari 登录自己的 GitHub（私有仓库），打开同一个 Actions 运行详情，下载 `Asakai-unsigned`。Safari 下载目录通常在“文件”→“浏览”→ iCloud Drive/我的 iPhone → Downloads/下载；以 Safari 下载列表实际位置为准。点击外层 ZIP 自动解压，打开解压文件夹，确认看得到 `Asakai.ipa`（不是 `.zip` 或 `.app`）。也可以把 Windows 已校验的 IPA 经自己的 iCloud Drive 或其它已获准的个人文件传输方式复制到 iPhone 的文件 App；不使用客户电脑、客户 Teams 或公用上传站。

你已经安装 SideStore，原则上不必重新初装。按 [SideStore 官方安装指引](https://docs.sidestore.io/docs/installation/install.html) 和当前安装版本核对：

1. 连接 Wi-Fi；按你当前 SideStore 版本启用其本地 VPN（官方当前指引为 LocalDevVPN，旧版可能不同）。
2. 打开 SideStore → My Apps（我的 App）→ `+`（导入本地 IPA，版本不同位置可能不同）。文件选择器中进入刚才的 Downloads/解压目录，选择 `Asakai.ipa`。或者在文件 App 共享菜单选择 SideStore（如果该版本提供）。
3. 在 SideStore 内由你自行确认重签并安装。不要上传 Apple 账号、签名证书、配对文件或密钥到 GitHub、聊天、代码或任何第三方网站。若需要 Apple 账号，使用你已经在 SideStore 使用的个人账号，只在该 App 的合法签名流程中输入。
4. 若系统提示未受信任，按指引检查设置 → 通用 → VPN 与设备管理 → 开发者 App，信任你的开发者签名；若系统要求开发者模式，在设置 → 隐私与安全 → 开发者模式开启并按提示重启。若已正常开启不必重复。
5. 桌面应出现 Asakai。此时才算安装尝试；打开后应先看到“模拟 · 未采集”。未签名 IPA 不能直接从文件 App 点开安装，必须重签。
6. SideStore → My Apps 查看 Asakai 与 SideStore 自身剩余有效天数。使用 Wi-Fi 和本地 VPN，点剩余天数或 Refresh/Refresh All 刷新；不要等到过期。刷新成功后可按 SideStore 当前说明关闭 VPN，日常使用 Asakai 不要求 VPN 或电脑。自动后台刷新不是保证，请自己检查有效期。

截至核对日期，[Apple Personal Team 说明](https://developer.apple.com/help/account/basics/about-your-developer-account/) 规定免费个人开发账号通常每台设备最多 3 个 App，最多注册 10 个 App ID 和 3 台设备，相关有效期为 7 天；[SideStore FAQ](https://docs.sidestore.io/docs/faq.html) 说明 3 个 App 包含 SideStore 自身。实际可用名额、已安装版本、刷新策略、苹果限制随系统和账号状态变化，须在自己的 SideStore 里核实。配对文件失效（例如系统更新）时，按 SideStore 官方流程自行在个人 Windows 修复；不把它加入仓库。

## 6. 手机上按阶段验收

### A. 模拟（无权限）

横放手机，打开 App。首页默认模拟第二句问句；按上一句/下一句浏览三条固定示例。顶部显示设备、版本和资源状态；未识别时不得出现真实采集指示。该模式不申请麦克风权限，示例中文是写死的验收文案，**不代表 Apple 实际翻译**。横屏可滚动，正常字号顶部栏固定；辅助功能大字号允许整页滚动。

### B. 音源测试（不识别）

切换音源测试 → 选内置麦克风 → 确认仅使用获准音源 → 开始。首次出现系统麦克风用途说明，允许后对手机朗读。检查实际输入标识、Hz、声道数及 dBFS 电平。没有录音文件。拒绝时 App 提示打开系统设置，重新允许后手动开始。请连续启停三次，再测系统来电/中断、按 Home 进入后台：均应停止，不自动恢复。采集运行时保持屏幕常亮，停止恢复自动锁屏。

### C. 资源准备（先联网）

切换实时字幕 → 检查设备资源 → 准备日语资源（系统下载 Speech 模型）→ 准备日中翻译（系统下载确认，允许日语和简体中文资源）。两个资源状态应为已安装；若翻译语言对不支持，仍可显示日语，失败行可以重试。语言下载与识别分开，开始采集不会隐式下载语言包。Apple Intelligence 若未启用，可在系统设置核实；即使不可用，也可关闭设备模型选句开关，继续用固定句库。系统下载可能在取消 App 等待后继续由 OS 管理。

### D. 实时字幕（先读自己的练习）

「日语快速出字」默认开启。识别器给出临时文字后，页面立即显示并允许修正。首批字数和刷新间隔由系统决定。人名、术语等识别准确率可能下降，可停止采集后关闭该开关。两种模式都只翻译已定稿片段。

如果觉得出字慢，停止后打开「诊断」查看首批字数、首次出字估算和临时更新间隔。按 [D08 对比表](Docs/DEVICE_CHECKLIST.md) 用同样的练习比较两种模式，分开判断日语出字、定稿和中文翻译分别花了多久。

选择内置麦克风、勾选授权提示、开始实时字幕。朗读 [练习与验收文本](Docs/DEVICE_CHECKLIST.md) 的三句，中间停顿。临时识别只显示日语，最终稳定片段才提交翻译。回答候选固定按待确认、肯定、否定/婉拒排序；后两条只有事实成立才可以照读。对已停止时的翻译失败行，可点重试（只处理留存文本，不重新启麦克风）。新开会话清空旧字幕；“清空”会停止并清除历史与上下文。停止保留当前稳定字幕供查看；迟到的结果不得回填。

准备好资源后，退出 SideStore，关闭网络（飞行模式后确认 Wi-Fi 也关掉），用自己的素材再次开始。检查识别和翻译确实可运行，记录真实结果，不能用模拟页冒充。设备模型不可用、识别错误、翻译错误均由独立状态提示。30 分钟练习验证发热、耗电、是否掉线、内存和字幕延迟。若 App 卡顿或输入队列积压，它应停止而不是继续产出可能缺失的字幕。

### E. 后续 USB-C 外接输入（只接授权的个人设备）

连接图：

```text
个人电脑 3.5 mm 耳机输出（低音量开始）
          |
      双耳机分线器
      /          \
有线耳机       具有 ADC/LINE IN 的 USB-C 音频采集设备
                    |
              iPhone 15 Pro Max USB-C

电脑发言：电脑自带或独立 USB 麦克风 → Teams 选择该麦克风
```

普通 USB-C 转 3.5mm 耳机 DAC 只负责输出，不一定具备音频输入；不要买错。确认设备支持 iPhone 的 USB Audio Class 输入、供电及模拟线路电平。耳机电平可能使麦克风输入削波，优先真正 line-in，先低音量，再以电平计调整；必要时使用匹配阻抗的衰减/隔离方案。避免将耳机输出接电脑发言麦克风输入或形成回授。分线器通常不传递耳麦的麦克风线，电脑发言麦克风要独立确认。无需手机登录 Teams。

先在 App 音源测试选择 USB 输入。实际端口必须显示 `USBAudio` 对应的端口、采样率/声道及有声电平，否则不要开始。支持唯一 USB 输入，不自动选择多个设备，不支持蓝牙/普通耳麦麦克风作为外接替代。拔线或切换实际端口应自动关闭处理、显示错误，严禁自动退回手机麦克风；重新连接后必须手动选中并开始。实时字幕复用完全相同的采集路径。USB 设备的实际行为、断开事件延迟、增益及 SideStore 安装仍待真机验证。

## 7. 常见问题

| 现象 | 处理 |
|---|---|
| Actions 没有 Run workflow | 确认 `.github/workflows/ios_build.yml` 位于默认分支；Actions 已启用；有写权限。 |
| Xcode 26.6 找不到 | 核对 runner 官方清单，修改固定路径及版本，重新执行；不要回退 Xcode 16。 |
| iOS 编译错误 | 下载该次构建记录，保留第一条完整错误、提交号和 SDK 版本。 |
| Test failed / device-release skipped | 查看 SimulatorTests.xcresult 和 simulator-tests.log；先修复测试，再生成 IPA。 |
| 无 Asakai-unsigned | 真机 job 未成功；检查构建/校验日志。禁止用模拟器文件替代。 |
| SideStore 提示签名、证书或 App ID 限额 | 核对剩余名额、原账号及当前官方限制；保持 Bundle ID 一致，避免不必要地撤销其他 App 的证书。 |
| SideStore 无法刷新 | 核对 Wi-Fi、本地 VPN、有效配对文件及 SideStore 有效期；按官方指引处理，必要时个人 Windows 修复。 |
| 装不上或无法打开 | 先核对 iOS≥26、arm64/iPhoneOS 校验报告、SHA、开发者模式与信任。若重签仍失败保留错误文本；未做 SideStore 实机验证。 |
| 麦克风没电平 | 设置中恢复权限；检查实际输入、USB 是否支持采集、音量；断开其他音源并手动重新开始。 |
| 日语资源缺失 | 联网点准备日语资源；查看剩余存储及系统支持情况，等待系统安装完成后重新检查。 |
| 中文翻译失败 | 确认 ja→zh-Hans 为已安装，必要时停止采集并准备日中翻译，随后重试该行。无云端降级。 |
| 模型不可用 | 核对 Apple Intelligence 设置和下载状态，固定句库照常工作。 |
| App 退到后台/来电后停止 | 设计行为。重新确认音源和权限，手动开始。 |
| 断网后不可用 | 先确认语言模型和翻译资源真的安装、签名仍有效；系统资源可能被回收。保留诊断，不上传会议文本。 |

## 8. 开发入口（Windows VS Code）

```text
Asakai/
├─ Asakai.xcodeproj/                  已生成工程 + 共享 Asakai Scheme
├─ App/
│  ├─ AsakaiApp.swift                 SwiftUI 界面、资源准备 sheet、诊断
│  ├─ MeetingModel.swift              MainActor 状态、任务和会话生命周期
│  ├─ AudioCapture.swift              AVAudioSession/Engine、输入门控、格式转换
│  └─ DeviceServices.swift            Speech、Translation、Foundation Models
├─ Core/                              纯 Swift 字幕及回答策略，App 与 SwiftPM 共用
├─ Tests/CoreTests.swift              共享 XCTest（SwiftPM / iOS XCTest）
├─ Tests/DevicePipelineTests.swift    iOS 专用的快速出字配置、音频转换、电平与资源准备测试
├─ Package.swift                      Linux/macOS 核心独立构建
├─ Config/                            Base.xcconfig、Info.plist
├─ Scripts/                           生成工程、选 SDK/模拟器、构建和校验 IPA
├─ .github/workflows/ios_build.yml    仅手动 Actions
└─ Docs/                              构建记录、验收、架构、官方 API 核对
```

如果安装 Python（3.9+），在 Windows 根目录运行：

```powershell
python Scripts/generate_project.py --check
python -m unittest discover -s Scripts -p 'test_*.py' -v
```

添加或删除 `App/`、`Core/`、`Tests/` 下的 `.swift` 文件后，用 Python 3.10+ 运行 `python Scripts/generate_project.py`，提交生成结果。生成器 v1 仅用 Python 标准库、ID 确定性、无需 XcodeGen 或第三方依赖。不要同时手改生成的 pbxproj，下次生成会覆盖。

可选 WSL Linux + Swift 6.2+，或 Mac 终端，运行 `swift test`、`swift build -c release`，测试纯逻辑；Windows 上仅 VS Code 不能构建 iOS App。Mac 用户可以 `open Asakai.xcodeproj` 选择共享 `Asakai` scheme，运行模拟器测试，或 `export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer` 后 `bash Scripts/build_device.sh`。真机签名不在工程自动构建范围内。

源代码未设置任何网络服务实现。以后若经单独授权接入文本服务，参考 `TextTranslationService` 接口，须另做授权、数据最小化和隐私审查；不要直接发送音频或未授权的字幕。
