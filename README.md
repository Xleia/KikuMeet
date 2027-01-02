# KikuMeet 会议助手 · v0.5.0 开发版

在 iPhone 上听日语 IT 会议、核对中文、组织并照读日语发言。仅处理自己的练习或明确获准的音源，会议默认不保存。

- **开会**　确认外接有线设备，或主动选择手机麦克风练习。点击开始才收音。拔线、锁屏、退后台会暂停，继续前复核原音源。
- **听会**　最新日语在上，中文在下。向下滚动回看，点「回到最新」恢复跟随。点铅笔修正或恢复日语。历史行点一下显示操作。
- **发言**　在「我想说」输入中文得到一条日语。点字幕「回答」锁定该句，点生成才请求。无输入且本场已授权 AI 时先看三个中文方向，选中后直接照读。关闭引用恢复普通发言。
- **照读**　假名和中文回译辅助阅读。分栏箭头只切换两种占比。历史发言留在发言区，新会成功开始后清空。
- **会后**　主动保存后，到「已保存的会议」检索、左滑删除、[整理摘要与待办](Docs/V041_DEVELOPMENT.md)或[导出 TXT / Markdown](Docs/V042_DEVELOPMENT.md)。整理授权独立于实时会议。
- **隐私**　配置 AI 服务不会自动发送内容。发言与定稿增强分开授权，进入后台或结束后失效。请勿使用客户会议、凭证或机密信息做测试。

## 1. 当前版本

本分支为 v0.5.0 (24)，详见[实时沟通重构与验收清单](Docs/V050_DEVELOPMENT.md)、[有线音频](Docs/V043_WIRED_AUDIO.md)及[路线图](Docs/ROADMAP.md)。版本见 [Base.xcconfig](Config/Base.xcconfig)。最低 iOS 26.0，默认 Bundle ID 为 `com.asakai.practice`，工程和 Scheme 仍使用 `Asakai`。本地检查命令见第 8 节。

请按[构建记录](Docs/BUILD_RECORD.md)核对产物、提交和验收状态。下文 v0.3.3 的文件名和构建号是旧版示例，测试新版本时以本次构建的校验报告为准。

## 2. Windows 第一次准备

1. 在个人 Windows 11 安装 [Git for Windows](https://git-scm.com/download/win) 和 [VS Code](https://code.visualstudio.com/)。Windows 不需要 Xcode；可选安装 Python 3 和 WSL Swift 用于核心测试。
2. 打开包含 `Asakai.xcodeproj`、`.github` 和本 README 的项目根目录。若从源码 ZIP 开始，请先解压并确认包含 `.github/workflows/ios_build.yml`。
3. iPhone：设置 → 通用 → 关于本机，确认 iOS 版本至少 26.0。低于 26 无法安装本工程产出的 App；不要只改部署版本绕过。Apple Intelligence 是否已启用、是否支持日语、翻译资源是否装好，由 App 实际检查。Apple Intelligence 非字幕/固定句库的必要条件。
4. 在 [GitHub 新建仓库](https://github.com/new) 前，先确认个人账号及预算。[Actions 计费说明](https://docs.github.com/en/billing/concepts/product-billing/github-actions) 列出了当前 GitHub Free 私有仓库每月 2,000 包含分钟及 500 MB 包含产物存储（不代表 2,000 实际 macOS 分钟；不同 runner 消耗/费率不同，政策可能改变）。在 GitHub Settings → Billing and licensing/usage 和 Budgets 中检查余额、存储、macOS 计费及超额支出限制；如无法确认不收费，先不要运行。不要选 xlarge/large runner。

首次从源码 ZIP 搭建独立仓库时才需要第 3 节。已经从 GitHub 克隆的工作区可跳过。

## 3. 创建私有仓库并上传源码

在 GitHub 创建 `Asakai` 私有（Private）空仓库，不要选择初始化 README、.gitignore 或 License。不要上传客户文件、会议文本、配对文件、Apple 凭证或证书。若已存在仓库，先检出并备份，切勿直接覆盖或 force push。

用 VS Code 打开解压后的项目根目录。菜单 Terminal → New Terminal，选择 PowerShell。执行（替换 `YOUR_USERNAME` 为你自己的 GitHub 用户名）：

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
2. 选择 **Asakai iOS build (unsigned)** → **Run workflow**，选择目标分支（本开发版为 `develop`），保持 `bundle_id` 一致，选择 `build_mode`。工作流仅手动触发。
3. 选择 `runner`。验证 iOS 27 时用 `xcode-27`，保留最低部署版本 iOS 26.0。[工作流](.github/workflows/ios_build.yml) 每次只启动一个标准 macOS 任务，超时 60 分钟。两种模式都检查输入、工程、plist 和 Python 校验用例，并构建、校验未签名 arm64 iPhoneOS Release 包。

| 标准运行器 | 固定 Xcode | full 模拟器 |
|---|---|---|
| `macos-26`（默认） | 26.6 | iOS 26.x，iPhone 17 Pro Max |
| `macos-26-intel` | 26.6 | iOS 26.x，iPhone 17 Pro Max |
| `xcode-27` | 27.2 | iOS 27.x，iPhone 18 Pro Max |

等待运行器期间还没有开始编译。若 GitHub 在分配机器前取消任务，确认没有其他运行中的构建，再选择可用的标准运行器。切换系统版本后要分开记录结果。

| 模式 | 打包前的 Swift 测试 | 适用场景 |
|---|---|---|
| `full`（默认） | 先跑 SwiftPM，再跑上表对应的模拟器测试 | 合并验证和真机验收前的完整检查 |
| `quick` | 跳过以上两步 | 已知改动的快速打包，不能据此确认 Swift 测试通过 |

成功时下载 **Asakai-unsigned**。失败时查看首个失败步骤及 **Asakai-build-failure** 中可用的日志和测试报告。产物保留 7 天。若找不到固定版本的 Xcode，核对 [26 系列](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md)、[Intel](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-Readme.md) 或 [Xcode 27 镜像](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md) 及 `Scripts/select_xcode.sh`。

### 下载、解压和 SHA-256 核对

以下文件名适用于 v0.3.3 构建完成后。v0.3.0 及更早版本仍使用 `Asakai.ipa`。

在 Windows 下载目录打开 PowerShell。如果浏览器在文件名后加了 `(1)` 等序号，把下方 ZIP 文件名换成本次下载的实际名称。

```powershell
Get-FileHash -Algorithm SHA256 .\Asakai-unsigned.zip
# 每次使用独立目录，避免混入先前解压的文件
$dest = "Asakai-unsigned-$(Get-Date -Format yyyyMMdd-HHmmss)"
Expand-Archive -LiteralPath .\Asakai-unsigned.zip -DestinationPath $dest
Set-Location -LiteralPath $dest
Get-ChildItem -Recurse
$expected = ((Get-Content -Raw .\KikuMeet-v0.3.3.ipa.sha256) -split '\s+')[0]
$actual = (Get-FileHash -Algorithm SHA256 .\KikuMeet-v0.3.3.ipa).Hash
if ($expected -ne $actual) { throw 'IPA SHA-256 校验失败，请重新下载' }
$actual
Get-Content .\device-validation.txt
```

核对 `device-validation.txt` 中的构建模式、提交和版本。上面的命令比较内层 IPA 与同包的校验文件。[构建记录](Docs/BUILD_RECORD.md) 中的外层摘要对应整个下载 ZIP，请与第一条命令输出的外层文件摘要核对。**只把 KikuMeet-v0.3.3.ipa 导入 SideStore，保留 IPA 的原始压缩格式。**

## 5. 在 iPhone 文件 App 中找到 IPA，并用 SideStore 重签

建议直接在个人 iPhone 的 Safari 登录自己的 GitHub（私有仓库），打开同一个 Actions 运行详情，下载 `Asakai-unsigned`。Safari 下载目录通常在“文件”→“浏览”→ iCloud Drive/我的 iPhone → Downloads/下载；以 Safari 下载列表实际位置为准。点击外层 ZIP 自动解压，打开解压文件夹，确认看得到 `KikuMeet-v0.3.3.ipa`（不是 `.zip` 或 `.app`）。也可以把 Windows 已校验的 IPA 经自己的 iCloud Drive 或其它已获准的个人文件传输方式复制到 iPhone 的文件 App；不使用客户电脑、客户 Teams 或公用上传站。

你已经安装 SideStore，原则上不必重新初装。按 [SideStore 官方安装指引](https://docs.sidestore.io/docs/installation/install.html) 和当前安装版本核对：

1. 连接 Wi-Fi；按你当前 SideStore 版本启用其本地 VPN（官方当前指引为 LocalDevVPN，旧版可能不同）。
2. 打开 SideStore → My Apps（我的 App）→ `+`（导入本地 IPA，版本不同位置可能不同）。文件选择器中进入刚才的 Downloads/解压目录，选择 `KikuMeet-v0.3.3.ipa`。或者在文件 App 共享菜单选择 SideStore（如果该版本提供）。
3. 在 SideStore 内由你自行确认重签并安装。不要上传 Apple 账号、签名证书、配对文件或密钥到 GitHub、聊天、代码或任何第三方网站。若需要 Apple 账号，使用你已经在 SideStore 使用的个人账号，只在该 App 的合法签名流程中输入。
4. 若系统提示未受信任，按指引检查设置 → 通用 → VPN 与设备管理 → 开发者 App，信任你的开发者签名；若系统要求开发者模式，在设置 → 隐私与安全 → 开发者模式开启并按提示重启。若已正常开启不必重复。
5. 重签安装后，竖屏打开「KikuMeet 会议助手」，在「设置 → 关于」核对版本 `v0.3.3`。在「设置 → 性能诊断」可核对完整构建号 `0.3.3 (12)`。启动及旋转时均不应自动收音。
6. 在 SideStore → My Apps 查看 KikuMeet 与 SideStore 自身剩余有效天数，按需提前刷新。

截至核对日期，[Apple Personal Team 说明](https://developer.apple.com/help/account/basics/about-your-developer-account/) 规定免费个人开发账号通常每台设备最多 3 个 App，最多注册 10 个 App ID 和 3 台设备，相关有效期为 7 天；[SideStore FAQ](https://docs.sidestore.io/docs/faq.html) 说明 3 个 App 包含 SideStore 自身。实际可用名额、已安装版本、刷新策略、苹果限制随系统和账号状态变化，须在自己的 SideStore 里核实。配对文件失效（例如系统更新）时，按 SideStore 官方流程自行在个人 Windows 修复；不把它加入仓库。

## 6. 手机上按阶段验收

### A. 会前

横竖屏打开首页，检查默认外接输入，未点击开始时不收音、不显示发言编辑器。检查设置中的音频、字幕、发言、AI、术语和设备诊断入口。

### B. 音源测试

在首页点「音源」，或从「设置 → 设备诊断 → 音源测试与设备选择」进入。外接模式下点「检测输入设备」，选中具体设备并确认有权测试后，检查实时电平。测试使用独立会话，不保存音频。可在「高级设置」中检查实际路由、声道、采样率和原始峰值，调整软件衰减或切换兼容性配置。

测试期间可调节支持此功能的设备输入增益。松手后显示系统回读值。「记住此设备的设置」默认开启，点「使用此设备」成功后才在本机保存增益与软件衰减。重新选中同一输入时载入，按端口类型和 UID 的摘要匹配，不保存设备名或原始 UID。关闭记忆并确认后清除该设备的已存数值。「恢复默认」使用本次调节前的系统增益并把软件衰减归零，重新确认后生效于后续选择。设备身份变化时请重新测试。

### C. 资源准备

在首页点「日语识别」或「本地翻译」，按需准备日语识别、日中和中日翻译资源。只缺翻译资源时仍可显示日语。AI 服务独立配置，练习优先使用本机资源。

### D. 实时字幕和回答

选择「手机麦克风 · 练习」，确认环境后点「开始会议」。用[自拟练习](Docs/DEVICE_CHECKLIST.md)逐项检查首字、初译、定稿、否定词、术语、手改和恢复原文。回看历史时继续朗读，确认位置稳定。依照[新版验收清单](Docs/V050_DEVELOPMENT.md)验证回答、转屏、键盘、放大、后台暂停和本机存档。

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

选择「外接音频 → 音源 → 检测输入设备」。核对实际类型和电平后，点「使用此设备」，再单独授权开会。USB、耳麦和线路输入须手选，蓝牙和未知端口不作为外接输入。外接断开时停止测试或暂停会议，重新连接原设备后手动继续。三种配置和历史验收方法见[有线音频专项清单](Docs/V043_WIRED_AUDIO.md)。

## 7. 常见问题

| 现象 | 处理 |
|---|---|
| Actions 没有 Run workflow | 确认 `.github/workflows/ios_build.yml` 位于默认分支；Actions 已启用；有写权限。 |
| 固定版本 Xcode 找不到 | 核对 runner 官方清单，修改固定路径及版本，重新执行；不要回退 Xcode 16。 |
| iOS 编译错误 | 下载该次构建记录，保留第一条完整错误、提交号和 SDK 版本。 |
| 测试失败 | 下载 Asakai-build-failure，查看 core-tests.log、simulator-tests.log 或 SimulatorTests.xcresult（如有）。 |
| 无 Asakai-unsigned | 检查运行结果、打包和上传步骤及产物保留期。 |
| SideStore 提示签名、证书或 App ID 限额 | 核对剩余名额、原账号及当前官方限制；保持 Bundle ID 一致，避免不必要地撤销其他 App 的证书。 |
| SideStore 无法刷新 | 核对 Wi-Fi、本地 VPN、有效配对文件及 SideStore 有效期；按官方指引处理，必要时个人 Windows 修复。 |
| 装不上或无法打开 | 先核对 iOS≥26、arm64/iPhoneOS 校验报告、SHA、开发者模式与信任。若重签仍失败保留错误文本；未做 SideStore 实机验证。 |
| 麦克风没电平 | 设置中恢复权限；检查实际输入、USB 是否支持采集、音量；断开其他音源并手动重新开始。 |
| 日语资源缺失 | 联网点准备日语资源；查看剩余存储及系统支持情况，等待系统安装完成后重新检查。 |
| 中文翻译失败 | 确认 ja→zh-Hans 为已安装，必要时结束会议并准备日中翻译，随后重试该行。默认只在本机翻译。 |
| 模型不可用 | 检查本场授权、服务配置和网络。有输入时回退到中译日，无输入不生成。 |
| 会议退到后台或来电后暂停 | 核验原音源后手动点「继续」。恢复前台不会自动收音，AI 需重新授权。 |
| 断网后不可用 | 先确认语言模型和翻译资源真的安装、签名仍有效；系统资源可能被回收。保留诊断，不上传会议文本。 |

## 8. 开发入口（Windows VS Code）

```text
KikuMeet/
├─ Asakai.xcodeproj/                  已生成工程 + 共享 Asakai Scheme
├─ App/
│  ├─ AsakaiApp.swift                 SwiftUI 界面、资源准备 sheet、诊断
│  ├─ MeetingView.swift               会前、会中、结束与两种分区
│  ├─ LiveConversation.swift          引用、候选、草稿和发言历史
│  ├─ MeetingModel.swift              MainActor 状态、任务和会话生命周期
│  ├─ AudioCapture.swift              AVAudioSession/Engine、输入门控、格式转换
│  └─ DeviceServices.swift            Speech、Translation、Foundation Models
├─ Core/                              纯 Swift 字幕及回答策略，App 与 SwiftPM 共用
├─ Tests/CoreTests.swift              共享 XCTest（SwiftPM / iOS XCTest）
├─ Tests/MeetingLifecycleTests.swift  计时、字幕、续会与后台授权测试
├─ Tests/DevicePipelineTests.swift    iOS 专用的启动、资源准备、音频转换、缓冲池与电平测试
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

会议语音、字幕翻译和固定回答保持本地处理。「我想说」、日语汇报与智能回答可按配置及授权向指定 HTTPS 服务发送文字。背景、定稿与自动回答分别授权，不发送音频。测试连接使用合成短句，模型列表和测试均需确认。API Key 只在手机内填写。
