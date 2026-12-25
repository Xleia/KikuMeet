# Asakai v0.1.0 实际构建及测试记录

日期：2026-12-25。原始日志见 [Logs/local-checks.txt](Logs/local-checks.txt)。工作区开始时 `/mnt/data` 无现有工程，新建独立 `Asakai` 目录，未覆盖其他工作；没有创建远程仓库、访问私人账号、推送或调用 GitHub Actions。

## 本次实际环境

- Linux x86_64；Swift 6.2.1；Python 3.13.5；Git 2.47.3。
- `xcodebuild` 不存在；没有 iPhoneOS/Simulator SDK、macOS、连接的 iPhone 或 USB 音频硬件。不能运行 Xcode 或验证实际安装。在线资料确认 macOS 26 runner 的 Xcode 26.6 / iOS 26.5 SDK，但尚未在该 runner 编译。

## 已运行通过

| 命令 | 实际结果 | 范围 |
|---|---|---|
| `python3 Scripts/generate_project.py --check` | 通过 | 确定性 pbxproj 和共享 Scheme 完全一致 |
| `plutil -lint -- Asakai.xcodeproj/project.pbxproj Config/Info.plist` | 两个 OK | 属性列表语法，不代表 Xcode 工程可编译 |
| `swiftc -frontend -parse App/*.swift Core/*.swift Tests/*.swift` | 通过 | 全部 Swift 文件语法解析，**不解析 Apple 模块类型** |
| `bash -n Scripts/build_device.sh` 和 `select_xcode.sh` | 通过 | shell 语法，不是实际构建 |
| Python XML / YAML 结构断言 | 通过 | Scheme 两个 target ID、manual-only workflow、两个独立 job、runner 与依赖；不是 GitHub 执行 |
| `swift build -c release` | 通过 | **纯 Swift 核心库**生产优化构建；不是 iOS App Release |
| `swift test` | 13 项，0 失败 | 同一份 Core XCTest，实际在 Linux 运行 |
| `python3 -m unittest discover -s Scripts -p 'test_*.py' -v` | 6 项，0 失败 | 人工构造 Mach-O 头部模拟校验，不产生 IPA |

### Swift XCTest（13 项）

| 测试 | 结果 |
|---|---|
| `testAcceptanceFixturesAndFallback` | PASS，三句固定示例语义与问句/请求/陈述策略、模型不可用回退；非真实翻译 |
| `testBoundAndEviction` | PASS，12 行上限、清空、旧行淘汰 |
| `testConfirmationRequestSpecificAndUnrelatedOutputRejected` | PASS，再次确认请求及不相关模型候选拒绝 |
| `testCoveredRangeReplacement` | PASS，覆盖多个稳定时间范围、旧回填作废 |
| `testDuplicateVersusRealRepeat` | PASS，同时间重复合并、不同时间重复保留 |
| `testExternalUnplugAndSwitch` | PASS，纯逻辑 USB 断开／手机麦克风替换／其他 USB UID 拒绝；非实机拔线 |
| `testModelOutputValidation` | PASS，错误顺序、自由承诺、陈述句模型输出拒绝 |
| `testOutOfOrderAndRevision` | PASS，乱序译文按行回填、旧 revision 拒绝 |
| `testRetryInvalidatesOldToken` | PASS，重试提高 revision |
| `testStopAndRestartLateCallbacks` | PASS，停止及新会话隔离 |
| `testTextOnlyRetryAfterStopUsesFreshEpoch` | PASS，停止后仅文本重试、新 epoch |
| `testThreeIndependentStartStopCycles` | PASS，模拟三次生命周期，不是真实麦克风启停 |
| `testVolatileRevisionAndRevocation` | PASS，临时覆盖及撤销、最终去重 |

### Python IPA 校验模拟（6 项）

通过：合法 arm64 iOS Mach-O 头，拒绝 arm64 模拟器 platform 7、x86、已有签名、旧最低版本、截断 load command。未构造或交付虚假可安装 IPA。真正 ZIP、plist、可执行文件及签名检查由 `Scripts/build_device.sh` 和 `validate_ipa.py` 在真机 Release job 执行。

## 未运行 / 阻塞

| 项目 | 状态 |
|---|---|
| Xcode `-list`、iOS SDK 符号 typecheck、编译链接、concurrency warnings | 未运行（无 Apple SDK）；第一次 Actions 可能需要根据实际报错修正 |
| iOS Simulator XCTest | 未运行 |
| iPhoneOS arm64 Release、真实 Mach-O 验证、IPA 构建 | 未运行，**未提供 IPA** |
| SideStore 实际重签及安装、资源下载、音频格式转换 | 未运行 |
| 真机权限、三次启停、来电、后台、断网三句、外接拔线、30 分钟 | 未运行，见真机验收清单 |

## 交付决定与下一步

默认 Bundle ID `com.asakai.practice`（可改，之后保持稳定）；iOS 26.0 部署、Xcode 26.6 固定，Swift 5 language mode + complete concurrency 警告（Swift 6 编译器）。用项目内 Python 生成器代替第三方工程生成工具。Foundation Models 受限生成 ID 并回退固定句库，不能随意生成事实。每个 Speech final phrase 作为稳定单元，部分重叠歧义保守处理，启发式句型分类与音频实时性能仍需实测。详见 [ARCHITECTURE.md](ARCHITECTURE.md)。

先按 README 创建私有仓库并核实预算，再手动运行 Actions；两 job 真正通过且 IPA 校验成功后才重签安装。首次失败时以原始 Xcode error/SDK 为依据继续开发；不要把 Linux 通过记录当成 iOS 通过记录。安装后按 D01–D15 真机验收。
