# KikuMeet 会议助手 · v0.4.3 开发版

在 iPhone 上识别日语、显示简体中文翻译，并为定稿的提问和请求提供回答建议。只处理自己的练习或明确获准的音源。请勿上传客户会议、凭证或机密信息。

- **会前准备**　首页选填背景和进度，确认发送内容后生成带假名和中文对照的日语汇报。支持跳过，详见[会前准备与智能回答](Docs/V031_DEVELOPMENT.md)。
- **我想说**　在「会议」页手动生成自然职场日语，支持假名、回译、改写和全屏照读。默认使用本地翻译，选用外部服务请先读[配置与验收说明](Docs/V030_DEVELOPMENT.md)。
- **开始会议**　竖屏准备语言资源、选择音源并确认授权。横屏自动显示历史和当前字幕，旋转不会启动麦克风。结束后可临时回看，默认不保存。
- **本机会议记录**　结束后在首页、会议页「Aa」或本场历史选择「保存本场」，确认后才写入这台设备。在「已保存的会议」筛选日期、搜索标题和双语字幕、左滑删除。详见[隐私边界与验收清单](Docs/V040_DEVELOPMENT.md)。
- **会议摘要与待办**　结束后从首页、会议页「Aa」或已保存的详情进入。可选本机规则、可用的 Apple 模型，或逐次确认后向已配置的 AI 服务发送本场日语定稿和编号。可展开原文、核对和更正负责人。结果不自动保存，可主动导出。详见[使用说明与验收清单](Docs/V041_DEVELOPMENT.md)。
- **会议导出**　结束后或从已保存的详情导出日语原文、中文译文。在摘要结果页还可选摘要和待办。预览 TXT 或 Markdown 后，自主选择存储或分享。详见[导出和隐私说明](Docs/V042_DEVELOPMENT.md)。
- **暂停与续会**　点「暂停」保留本场，点「继续」重新核验原音源，红色方块用于确认结束。后台及锁屏默认暂停，详见[连续会议手册与待验收清单](Docs/V032_DEVELOPMENT.md)。
- **IT 术语**　在「设置」或会议页「Aa」打开[IT 术语词库](Docs/V033_DEVELOPMENT.md)，按 11 类查阅 600 个词条。可以搜索中文、日语、假名和缩写，查看会议例句或自定义词条。
- **调整显示**　在设置或快捷设置中切换双语、仅日语或仅中文。术语可独立控制字幕提示和 AI 生成，原始字幕与正式译文保持原样。
- **开发入口**　[架构与数据流](Docs/ARCHITECTURE.md) · [v0.2.2 功能说明](Docs/V022_DEVELOPMENT.md) · [路线图](Docs/ROADMAP.md) · [真机验收](Docs/DEVICE_CHECKLIST.md)。本地检查命令见第 8 节。

## 1. 当前版本

`develop` 当前为 v0.4.3 (21)。相邻的未完定稿先组句再翻译。编辑草稿仅留在本场内存中。手动暂停和结束会处理已采入的句尾。点本场定稿旁的铅笔或长按正文可选词、手动改字、恢复原文或重译，缩放图标即时切换。IT 术语增强默认关闭，见[使用与验收说明](Docs/V043_DEVELOPMENT.md)。版本配置见 [Base.xcconfig](Config/Base.xcconfig)。最低 iOS 26.0，默认 Bundle ID 为 `com.asakai.practice`，工程与 Scheme 继续使用 `Asakai`。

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

### A. 模拟（无权限）

竖屏打开「设置 → 模拟演示」，用「上一句」「下一句」浏览三条固定示例。默认显示第二句。此工具不申请麦克风权限，中文为预置文案。

### B. 音源测试（不识别）

竖屏打开「设置 → 音源测试」，选内置麦克风，确认音源授权后点「开始音源测试」。首次允许麦克风访问后朗读，检查实际端口、Hz、声道数及 dBFS 电平。测试使用独立的会话，不清除会议字幕。连续启停三次，再测来电和后台停止。

### C. 资源准备（先联网）

竖屏打开「首页 → 资源检查 → 管理语言资源与权限」或「设置 → 语言资源管理」，按需点「准备日语资源」「准备日中翻译」，完成后点「重新检查」。日语识别资源就绪后可开始会议。中文资源缺失时仍可读日语，结束会议后可准备资源并重试失败行。设备模型不可用时仍有固定话术。

### D. 实时字幕（先读自己的练习）

在首页点音源名称选「内置麦克风」，勾选音源授权，点「开始会议」。朗读[三句练习](Docs/DEVICE_CHECKLIST.md)，中间停顿。默认开启「快速日语字幕」，临时日语可随识别修正。结束后在「设置 → 性能诊断」查看首次出字和定稿延迟。

「快速中文翻译（实验）」默认关闭。开启后，临时译文可能漏掉句尾否定，只有定稿才进入历史或生成回答。回答默认显示「待确认」，仅在事实成立时使用「肯定」或「婉拒」。锁定后可继续听下一句，同时保留原问题和回答。

横屏左侧显示本场定稿历史，手动向上回看并离开底部超过 24 pt 时暂停跟随，点「回到最新」恢复。暂停或结束后可回看和重试失败译文。**新会议成功启动后才会替换上一场。** 取消或启动失败时仍可回看。确认「结束并清空」会立即删除本场内容。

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

先在 App 音源测试选择 USB 输入。实际端口必须显示 `USBAudio` 对应的端口、采样率/声道及有声电平，否则不要开始。支持唯一 USB 输入，不自动选择多个设备，不支持蓝牙/普通耳麦麦克风作为外接替代。拔线或切换实际端口应自动关闭处理、显示错误，严禁自动退回手机麦克风；实时会议会暂停，重新连接原设备后须手动点「继续」。音源测试则须重新开始。实时字幕复用完全相同的采集路径。USB 设备的实际行为、断开事件延迟、增益及 SideStore 安装仍待真机验证。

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
| 中文翻译失败 | 确认 ja→zh-Hans 为已安装，必要时结束会议并准备日中翻译，随后重试该行。无云端降级。 |
| 模型不可用 | 核对 Apple Intelligence 设置和下载状态，固定句库照常工作。 |
| 会议退到后台或来电后暂停 | 核验原音源后手动点「继续」。后台采集需按场开启，系统中断仍会暂停。 |
| 断网后不可用 | 先确认语言模型和翻译资源真的安装、签名仍有效；系统资源可能被回收。保留诊断，不上传会议文本。 |

## 8. 开发入口（Windows VS Code）

```text
KikuMeet/
├─ Asakai.xcodeproj/                  已生成工程 + 共享 Asakai Scheme
├─ App/
│  ├─ AsakaiApp.swift                 SwiftUI 界面、资源准备 sheet、诊断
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
