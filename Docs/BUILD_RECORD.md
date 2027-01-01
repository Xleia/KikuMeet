# KikuMeet 构建及测试记录

## 2027-01-01 · v0.5.0 (24) 实时沟通重构

分支 `develop`，未合并 main。仅使用合成数据和测试替身，未连接真实 AI 业务服务，未签名或安装。

| 验证范围 | 实际结果 |
| --- | --- |
| Windows 本地 | 工程与共享 Scheme、Swift 文件引用、Info.plist、Python 25 项和变更格式通过。未在 Windows 运行 Swift 或 Xcode |
| [第 36 次 full](https://github.com/Xleia/KikuMeet/actions/runs/53126718489) | [18130a6](https://github.com/Xleia/KikuMeet/commit/18130a61c2fe75ec7f56debf688cf0f7e7f13ccc) 通过，SwiftPM 111 项，模拟器 180 项。发现草稿写入绑定并发警告，此包已由第 37 次替代 |
| [第 37 次 full](https://github.com/Xleia/KikuMeet/actions/runs/53128180769/job/164518453375) | [5522a0c](https://github.com/Xleia/KikuMeet/commit/5522a0cd26a11e7ef38ebb1979b9592279a0814c) 通过，macos-26-intel，Xcode 26.6。Python 25 项，SwiftPM 111 项，0 失败 |
| iOS 模拟器 | 第 37 次共 181 项通过，包含共享核心测试。新增的手输草稿拒绝迟到候选测试通过。草稿并发警告消失。Xcode 跳过未依赖的 AppIntents 元数据提取 |
| iPhoneOS Release | [第 37 次未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/53128180769/artifacts/18397177407) 已回读核对 full、提交、0.5.0 (24)、com.asakai.practice、iOS 26、arm64、无后台音频、ZIP 结构、CRC 和两层 SHA-256 |
| 真机 | 未安装，未测试。横竖屏实显、真实日语识别、外接音频、离线资源、真实 AI 响应、会后存档和导出按[新版清单](V050_DEVELOPMENT.md)验收。30 分钟长测暂缓 |

- 验收候选包位于 `out/v0.5.0-build24-37/KikuMeet-v0.5.0.ipa`，仅保存在本机，未提交二进制文件。
- ZIP SHA-256 为 `c58ca500decd7f231eacc2266ff9352383406fe371e33138e2504198a2496750`
- IPA SHA-256 为 `e62f6f7eb2e04f31c78f47ef0a71e7373969709759e0aa6efada643222e952c3`

## 2027-01-01 · v0.4.3 (23) 外接输入增益

分支 `fix/v0.4.3-wired-audio`，未合并 main。[第 34 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52988291830) 在工程校验停止。Windows 与 macOS 对 InputGain 和 ITGlossary 排序不同，生成器改为按文件名字符串排序并重新生成工程。[24576dd](https://github.com/Xleia/KikuMeet/commit/24576dd154a0b89049238ff829f64719a42ae009) 的[第 35 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52988547407/job/164065039940) 通过。

| 范围 | 结果 |
| --- | --- |
| Windows 本地 | 工程与共享 Scheme、Python 24 项、变更格式和跨平台排序核对通过。未在本机运行 Swift 和 Xcode |
| Actions | macos-26-intel，Xcode 26.6。Python 24 项，SwiftPM 105 项通过 |
| iOS 模拟器 | 171 项通过，含核心测试。合成 PCM 覆盖跨块满幅、双声道、衰减前后读数、设备选择和增益隔离。Xcode 跳过未依赖的 AppIntents 元数据 |
| iPhoneOS Release | [未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52988547407/artifacts/18339174117) 已核对提交、full、0.4.3 (23)、com.asakai.practice、iOS 26、arm64、CRC 和 SHA-256 |
| 真机 | 构建完成时未检测到 USB iPhone，尚未安装。设备增益是否可调、调节前后信号、日语识别及拔线保护按[专项清单](V043_WIRED_AUDIO.md)验收 |

- ZIP SHA-256 为 `1e399f5dff8a521d5910281fbb3b9d81d9fa8361153fe59d12c0a011a0e3b629`
- IPA SHA-256 为 `b1e8adddb1af8c8058170b210c95ddbfeb885f561cddb624bd9e831a78263448`

## 2026-12-31 · v0.4.3 (22) 有线音频专项

独立分支 `fix/v0.4.3-wired-audio` 的 [2689605](https://github.com/Xleia/KikuMeet/commit/2689605d66190cbe5ce6b1d625b681d2d068ee51) 在[第 33 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52980755510/job/164039063879) 通过。使用 macos-26-intel 和 Xcode 26.6。未合并 main。

| 范围 | 结果 |
| --- | --- |
| Windows 本地 | 生成工程和共享 Scheme 核对通过，Python 24 项通过，提交格式检查通过。未在本机运行 Swift 或 Xcode |
| Actions | 工程和打包检查、Python 24 项、SwiftPM 核心 102 项通过 |
| iOS 模拟器 | 166 项通过（含核心测试），0 失败。覆盖手动选源、身份不符、超时、取消、续会和电平。使用合成数据。Xcode 提示未依赖 AppIntents 而跳过元数据提取 |
| iPhoneOS Release | [下载未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52980755510/artifacts/18337865473)。本机回读确认 full、提交、0.4.3 (22)、com.asakai.practice、iOS 26.0、仅音频后台模式、arm64、内外层 CRC 与 SHA-256 |
| 真机 | 未安装，待[有线输入专项验收](V043_WIRED_AUDIO.md)。设备实际类型、信号、路由切换与断开延迟、续会和长测均需实机验证 |

- ZIP SHA-256 为 `a200d2b9c73b499ea8a71a1a714c45ee9b24704ea8119efd9a1f5ffba5bd113f`
- IPA SHA-256 为 `6993a88455875bbd8d2c92ec1439f327d8f80c2fc9bab5148ac2e3cafb773cf5`

## 2026-12-31 · v0.4.3 (21)

[develop 的 e1b5375](https://github.com/Xleia/KikuMeet/commit/e1b5375c098702b9a5ae6e55655423243d7dacfc) 在 [第 32 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52936894144/job/163893177419) 通过。运行器为 macos-26-intel，Xcode 26.6。

| 范围 | 结果 |
| --- | --- |
| Windows 本地 | 工程、共享 Scheme、Python 24 项、补丁格式检查通过。未在本机运行 Swift 或 Xcode |
| Actions | 工程、打包检查和 Python 24 项通过。SwiftPM 核心 98 项通过，0 失败。新增组句、重放修订、上下文隔离和术语候选测试 |
| iOS 模拟器 | 156 项通过，0 失败，含共享测试。覆盖合并后的否定句及末句、主界面和历史编辑器重建、翻译错误重试与取消。使用合成事件和注入的错误，未访问真机语言包。日志中只有未依赖 AppIntents 而跳过元数据提取的警告 |
| iPhoneOS Release | 本机回读[未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52936894144/artifacts/18318548510)，核对 full、提交、0.4.3 (21)、com.asakai.practice、最低 iOS 26.0、仅音频后台模式、arm64、CRC 及两级 SHA-256 |
| 真机 | 按要求未安装、未回归、未合并 main。识别首选和碎句比例、实际离线重译、横竖屏与控制中心返回后的草稿仍待[同机验收](V043_DEVELOPMENT.md) |

[第 30 次](https://github.com/Xleia/KikuMeet/actions/runs/52935339024) 暴露不同采集轮次的时间重叠误判，909624a 限定为同轮比较并补充反例。[第 31 次](https://github.com/Xleia/KikuMeet/actions/runs/52935935552) 的核心测试通过，模拟器测试目标编译时发现 busy 断言未在 MainActor 内执行。e1b5375 修正后重跑完整流程。

- Asakai-unsigned.zip 的 SHA-256 为 `7bea249c2a8c8733181793f113ac26018e45843d303df30fe2671fa0d7dc9a85`。
- KikuMeet-v0.4.3.ipa 的 SHA-256 为 `9adc05a7573076450ddd08221095b590161c6ed1c46e1677aebe7293b5c996e0`。

## 2026-12-31 · v0.4.3 (20)

[develop 的 df8e84b](https://github.com/Xleia/KikuMeet/commit/df8e84b03bafc89067cd1e98d1a3c725b6704641) 在 [第 29 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52927190847/job/163861028488) 通过。运行器为 macos-26-intel，Xcode 26.6。

| 范围 | 结果 |
| --- | --- |
| Windows 本地 | 工程及共享 Scheme、Python 24 项、补丁格式检查通过。本机未运行 Swift 或 Xcode |
| Actions | 工程、打包检查和 Python 24 项通过。SwiftPM 核心 94 项通过，0 失败。新增 6 项覆盖候选隔离、连续纠错、重叠定稿和中文措辞 |
| iOS 模拟器 | 148 项通过，0 失败，含共享测试。资源准备测试原有的 Swift 6 并发警告位于 DevicePipelineTests.swift 第 135 行 |
| iPhoneOS Release | 本机回读[未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52927190847/artifacts/18315425758)，核对提交、full 模式、版本 0.4.3 (20)、com.asakai.practice、最低 iOS 26.0、仅音频后台模式、arm64、CRC 及 ZIP 和 IPA 的 SHA-256 |
| 真机 | 已覆盖安装。复测 8 组，T09 限应用内快照与预览通过，T02 异常中断受阻。T01、T04、T06、T07、T08、T10 未通过。详见[构建 21 对照清单](V043_DEVELOPMENT.md)。未合并 main |

KikuMeet-v0.4.3.ipa 的 SHA-256 为 `a4e36e129060aea136efb1af49897477b7f205f3d081055703b4511f70dfab3a`。

## 2026-12-31 · v0.4.3 (19)

[develop 的 ec92c41](https://github.com/Xleia/KikuMeet/commit/ec92c41ae4160aac7e3363532c238071aa0c5af1) 在 [第 28 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52915597748/job/163823244352) 通过。运行器为 macos-26-intel，Xcode 26.6。

| 范围 | 结果 |
| --- | --- |
| Windows 本地 | 工程与共享 Scheme 校验通过，24 项 Python 测试通过。未在 Windows 执行 Swift 或 iOS 编译 |
| Actions | 工程、打包检查和 24 项 Python 测试通过。SwiftPM 核心 88 项通过，0 失败 |
| iOS 模拟器 | 142 项通过，0 失败，包含共享测试。原有资源准备测试的并发警告位于 DevicePipelineTests.swift 第 131 行 |
| iPhoneOS Release | 已下载[未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52915597748/artifacts/18309907360)，核对构建模式、提交、版本、构建号、com.asakai.practice、最低 iOS 26.0、仅音频后台模式、arm64、CRC、产物 ZIP 和 IPA 校验值 |
| 真机 | iLoader 覆盖安装后[横竖屏验收](V043_DEVELOPMENT.md) 3 组通过、4 组失败、4 组受阻。缩放图标通过，纠错入口、术语和译文待修复。未合并 main |

KikuMeet-v0.4.3.ipa 的 SHA-256 为 `2b57f83750035961a103620e1c40cec9f0d2da4d380bedd6e321d116800f49ec`。

## 2026-12-31 · v0.4.2 (18)

[develop 的 707d826](https://github.com/Xleia/KikuMeet/commit/707d8269061bdf871b50b5dfdfae58efd192119d) 增加单场 TXT 和 Markdown 导出，缩放图标保持外框固定，内部沿分栏轴翻转。[第 27 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52782864110/job/163376004083) 在 macos-26-intel 和 Xcode 26.6 上通过。

| 范围 | 结果 |
|---|---|
| Windows 本地 | 工程与共享 Scheme 校验通过，24 项 Python 测试通过 |
| SwiftPM | 82 项通过，0 失败。覆盖选项隔离、空译文、手动负责人、Markdown 特殊字符及 5,000 条字幕 |
| iOS 模拟器 | 133 项通过，0 失败，含共享测试。验证两种类型的系统传输数据与预览一致，渲染并核对图标四个终态。DevicePipelineTests.swift 第 118 行原有并发警告仍在 |
| iPhoneOS Release | [未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52782864110/artifacts/18255827139) 已下载。核对提交、模式、版本、构建号、原 Bundle ID、仅音频后台模式、最低 iOS 26、arm64、CRC 及 SHA-256 |
| 真机 | 未签名、未安装、未合并。文件选取、分享、取消、动画中间帧和字幕恢复待[真机验收](V042_DEVELOPMENT.md) |

- Asakai-unsigned.zip SHA-256 `dd46553728f90f9b80d1b332ac37661d50ccb5e8f3942fa3a3fd2ecf821dd6e5`
- KikuMeet-v0.4.2.ipa SHA-256 `97d8e65f02081eca96b0fadbaeb1532e5ee97ad72898b606410294cd92760ea7`

## 2026-12-30 · v0.4.1 (17)

[develop 的 0483506](https://github.com/Xleia/KikuMeet/commit/0483506998838b001872b2b18be29f9ab82bb315) 将两个会议整理入口接入已有 AI 服务，新增逐次发送确认、失败回退和本次负责人更正。保留 Apple 模型及规则摘录，优化重复登记、姓名和期限识别，缩小分栏图形并减细笔画。[第 26 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52767148867/job/163322336816) 在 macos-26-intel 和 Xcode 26.6 上通过。

| 范围 | 结果 |
|---|---|
| 本地与云端 | 工程和共享 Scheme 校验通过，24 项 Python 测试通过。另以构建 16 的真机截图复核连续分隔线，构建 17 的代码绘制样本通过，调反状态后按预期失败 |
| SwiftPM | 77 项通过，0 失败。覆盖两种协议、请求字段、有效模型、错误返回、重复登记及姓名断句等 |
| iOS 模拟器 | 126 项通过，0 失败，含共享测试。验证外部服务取消、失败后不再外发、已成功批次保留和本地规则隔离。DevicePipelineTests.swift 第 118 行仍有原有并发警告 |
| iPhoneOS Release | [未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52767148867/artifacts/18248707081) 已下载。提交、版本、构建号、原 Bundle ID、仅音频后台模式、最低 iOS 26、arm64、CRC 和 SHA-256 已核对 |
| 外部服务与真机 | 使用合成材料和模拟响应。未访问用户 AI 服务，未签名、未安装、未合并。服务实际效果、姓名听写、临时更正和横竖屏显示待[单独验收](V041_DEVELOPMENT.md) |

- Asakai-unsigned.zip SHA-256 `88467168090a06b479903d8b98b61f2860fbac829f73b1500dbfb4c645634c7a`
- KikuMeet-v0.4.1.ipa SHA-256 `af0f23ba7ec023b38b86121228e5d242d2c398650dc20c8d826db3792dccf91a`

## 2026-12-30 · v0.4.1 (16)

`develop` 的 `15531ad` 实现 M04–M05、中文日期、红色左滑删除和方案 B 分栏箭头。[第 24 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52757989186) 在模拟器编译阶段失败，Swift 的隐式 `catch error` 遮蔽了同名视图状态。[88ef9c8](https://github.com/Xleia/KikuMeet/commit/88ef9c8e72edb4538841515f34fef016d86fd0d5) 将状态改名为 `failureMessage`，随后[第 25 次 full](https://github.com/Xleia/KikuMeet/actions/runs/52759195186/job/163295309991) 在 macos-26-intel 和 Xcode 26.6 上通过。

| 范围 | 结果 |
|---|---|
| 本地与云端 | 工程和共享 Scheme 校验通过，22 项 Python 测试通过 |
| SwiftPM | 71 项通过，0 失败。新增 8 项共享测试覆盖分句、来源、数字、否定、待办、分批和日期 |
| iOS 模拟器 | 118 项通过，0 失败，含共享测试。新增 4 项整理引擎测试覆盖分批回退、取消、超长输入和纯规则模式。DevicePipelineTests.swift 第 118 行仍有并发警告 |
| iPhoneOS Release | 下载[未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52759195186/artifacts/18244248671)，核对提交、版本、构建号、原 Bundle ID、音频后台模式、最低 iOS 26、arm64、CRC 和 SHA-256 通过 |
| 真机 | 未签名、未安装，未合并到 main。自动化使用合成输入和模拟模型输出，真实模型可用性、摘要准确性及横竖屏显示待[单独验收](V041_DEVELOPMENT.md) |

- Asakai-unsigned.zip SHA-256 `8d1c6526608062c65b026448b3896c12bf91d14b7db35b11176bb929fbd1cd80`
- KikuMeet-v0.4.1.ipa SHA-256 `41b91fda5533de3e3670f78a65cd557d237e37f4c6b9597b386ee7865bfe357c`

## 2026-12-30 · v0.4.0 (15)

[`develop` 的 1e87b2a](https://github.com/Xleia/KikuMeet/commit/1e87b2af05b1823f0ded206fd3b52bc1291999cc) 完成 M01–M03 和横竖屏照读箭头。[第 23 次 full 构建](https://github.com/Xleia/KikuMeet/actions/runs/52749759452/job/163263498179) 使用 macos-26-intel 和 Xcode 26.6，通过后已下载[未签名产物](https://github.com/Xleia/KikuMeet/actions/runs/52749759452/artifacts/18240388970)。

| 范围 | 结果 |
|---|---|
| 本地与云端 | 工程和共享 Scheme 校验通过，22 项 Python 测试通过 |
| SwiftPM | 63 项通过，0 失败。新增定稿保存范围、双语搜索与日期筛选测试 |
| iOS 模拟器 | 106 项通过，0 失败，含共享测试和 5 项存储测试。覆盖未保存时无写入、加密文件重读、重复保存、删除范围、损坏隔离、密钥不可用及排除备份标记。DevicePipelineTests.swift 第 118 行仍有并发警告 |
| iPhoneOS Release | 已核对提交、版本、构建号、SHA-256、CRC、arm64、最低 iOS 26、原 Bundle ID 及仅音频后台模式 |
| 真机 | 按要求未签名、未安装。设备钥匙串、锁屏文件保护、真实备份排除、点击及旋转显示仍需[单独验收](V040_DEVELOPMENT.md) |

- ZIP SHA-256 为 `291b3b56ed43e2ed2d1c7ff3f532bcf3df77cd043e53114ffeb163c6029826f7`
- IPA SHA-256 为 `4a7a4809c8e80ba17f875e3e707b52c7a38978cbf943d18af359095dca61a88e`

## 2026-12-30 · v0.3.5 (14)

KM-034-01。隐藏历史列表继续保留原尺寸，移入独立叠层，让当前字幕按可见宽度换行。放大入口改用加号放大镜，恢复按钮以实色背景显示左右或上下分区。仅显示图标，保留辅助功能名称和 44 × 44 pt 点击区域。

[`develop` 的 cb160d2](https://github.com/Xleia/KikuMeet/commit/cb160d20b4116845a762a8c039e86ab4f6358d3b) 通过[第 22 次 full 构建](https://github.com/Xleia/KikuMeet/actions/runs/52742708009/job/163239703131)，Xcode 26.6。

| 范围 | 结果 |
|---|---|
| 本地 | 工程检查和 22 项 Python 测试通过。旧版横屏真机样本触发裁切检查，边缘深色像素 474，按钮变化 786 |
| SwiftPM | 61 项通过，0 失败 |
| iOS 模拟器 | 99 项通过，0 失败，包含共享测试。DevicePipelineTests.swift 第 118 行有并发警告 |
| iPhoneOS Release | [Asakai-unsigned](https://github.com/Xleia/KikuMeet/actions/runs/52742708009/artifacts/18237973278) 已核验提交、版本、SHA-256、CRC 和 arm64 真机架构 |
| 安装 | iLoader 同标识覆盖后，USB 读回 0.3.5 (14)，描述文件验证通过，实际启动成功 |

- ZIP SHA-256 为 `8c8e511e76a80cfef732ff0acb6426cc869a518b2f5bcc3ba950dae2756dd3f6`
- IPA SHA-256 为 `eefaa33bc3db0d7b3592a9da77057b765daf352d8e99fe65257e21c5d83e1147`

**真机短会通过。** iPhone 15 Pro Max 浅色模式，内置麦克风采集自有练习 1 分 20 秒，结束后对同一场字幕做横屏 3 轮、竖屏 6 轮放大和恢复。每轮都比较恢复后及延迟复核两张图，历史和当前字幕采样区未出现空白或位置变化。横屏放大后日文及中文均在左栏内换行，右缘检查带深色像素 0，按钮变化 8627 像素。另测放大状态横转竖，左右分栏图标切换为上下分区，恢复正常。

竖屏读取历史控件会改变列表位置。仅检查顶部 5 个控件后，另两轮保持最新位置，已包含在上述 6 轮内。30 分钟长测按要求暂缓，未覆盖 USB 音频及全部 P0。截图、音频和设备日志均留在本机。

## 2026-12-30 · v0.3.4 (13)

仅处理 KM-033-01。v0.3.3 长会暂停后恢复分区，3 次出现历史区空白，最新定稿仍可见。恢复历史列表后原记录仍在。修复改为隐藏列表并保留正常分区尺寸、滚动状态和跟随模式。隐藏时不接收触摸或辅助功能焦点。

[`develop` 的 5feeaaf](https://github.com/Xleia/KikuMeet/commit/5feeaaf64d0e267f4d5ad35cd5212706dbc1352e) 通过[第 21 次 full 构建](https://github.com/Xleia/KikuMeet/actions/runs/52694992338/job/163080563471)，使用 macos-26-intel、Xcode 26.6 和 iOS 26.5 SDK。

| 范围 | 结果 |
|---|---|
| 本地及云端 | 工程、Scheme 及 22 项 Python 测试通过。另用本地截图检查脚本检出旧版 3 组空白，正常对照通过 |
| SwiftPM | 61 项通过，0 失败，涵盖放大时的分区尺寸和键盘优先布局 |
| iOS 模拟器 | 99 项通过，0 失败，含上述共享测试。该结果不代表实际长会中的屏幕绘制已通过 |
| iPhoneOS Release | [Asakai-unsigned](https://github.com/Xleia/KikuMeet/actions/runs/52694992338/artifacts/18217603133) 已下载，提交、版本、构建号、归档、CRC 和摘要已复核。arm64 未签名真机包，最低 iOS 26，保持 `com.asakai.practice` 和仅音频后台模式 |

- ZIP SHA-256 为 `963dd82ca05667122aa44feec38f2c82d4b17d680237fdc222d3e811db142759`
- IPA SHA-256 为 `3920de9f575271b4f2b64113fb61965de4dd16c53bc9eea24d693056f8eb548c`

真机回归待确认。保留 [v0.3.3 真机清单](V033_DEVICE_CHECKLIST.md) 的独立验收状态。

## 2026-12-29 · v0.3.3 (12)

[第 20 次 full 构建](https://github.com/Xleia/KikuMeet/actions/runs/52528188394/job/162514545334) 已通过。来源为 `develop` 的 [ae9549b](https://github.com/Xleia/KikuMeet/commit/ae9549bc99a08d5fbea765be4918fc01e7cbf1fb)，使用 macos-26-intel、Xcode 26.6 和 iOS 26.5 SDK。[第 19 次构建](https://github.com/Xleia/KikuMeet/actions/runs/52522764451) 因 SwiftUI 类型检查超时中止。修复将 MeetingView 拆为独立的视图属性，保留原布局和事件处理顺序。

| 范围 | 结果 |
|---|---|
| 工程和脚本 | 本地与云端各通过 22 项 Python 测试，工程及 Scheme 检查通过 |
| SwiftPM | 59 项通过，0 失败 |
| iPhone 17 Pro Max 模拟器，iOS 26.5 | 97 项通过，0 失败。包含上述 59 项，以及设备管线 14 项、表达助手 5 项、会议助手 11 项和会议生命周期 8 项 iOS 专用测试 |
| iPhoneOS Release | 已下载并复核版本、构建号、提交、摘要、归档结构和 CRC。arm64 真机未签名，最低 iOS 26.0，Bundle ID 为 `com.asakai.practice`，后台模式仅有音频 |

[下载 Asakai-unsigned.zip](https://github.com/Xleia/KikuMeet/actions/runs/52528188394/artifacts/18147909561)，有效期至 2027-01-05 13:27 UTC。解压外层 ZIP，使用 SideStore 导入 `KikuMeet-v0.3.3.ipa`。

- ZIP SHA-256 为 `748b956800994afc15f165e4ba130c74e24f08bc8772a39af76637dfd6b12583`
- IPA SHA-256 为 `c4caeb384df8f9c173924f57ae7aeb752d73d391bb21606c14509b1d080806d0`

测试文件 `DevicePipelineTests.swift:118` 仍有 Swift 6 并发警告。工程未引入 App Intents，Xcode 跳过相应元数据提取。真实中转、日语质量、USB 重连和锁屏采集等项目仍需[真机验收](V033_DEVICE_CHECKLIST.md)。未合并到 `main`。

## 2026-12-29 · v0.3.0 (9)

[第 18 次完整构建](https://github.com/Xleia/KikuMeet/actions/runs/52471015099/job/162322441937) 已通过，来源为 `develop` 的 [086ae2c](https://github.com/Xleia/KikuMeet/commit/086ae2c68dffc3d41600bd110c9989e19c55469d)，运行器为 `macos-26-intel`，Xcode 26.6。此前[第 17 次构建](https://github.com/Xleia/KikuMeet/actions/runs/52470111681)在假名模块编译时失败，已修复地区标识类型和中译日资源准备的并发警告。

| 范围 | 结果 |
|---|---|
| Windows 本地 | 工程和共享 Scheme 一致，Python 测试 9 项通过，Swift 语法树解析与差异格式检查通过 |
| Actions 工程及脚本 | 工程、plist、共享 Scheme 及 9 项 Python 测试通过 |
| SwiftPM | 34 项核心回归与 5 项表达逻辑测试通过 |
| iOS 26.5 模拟器，iPhone 17 Pro Max | 58 项通过，0 失败。包含上述 39 项、14 项设备管线测试和 5 项表达助手测试 |
| iPhoneOS Release | 下载后再次校验。版本 0.3.0 (9)，Bundle ID 为 `com.asakai.practice`，最低 iOS 26.0，arm64 真机未签名，ZIP 和 IPA 结构、CRC、摘要、构建模式与提交均匹配 |

[下载 Asakai-unsigned.zip](https://github.com/Xleia/KikuMeet/actions/runs/52471015099/artifacts/18124022313)（2027-01-05 07:27 UTC 到期）。

- ZIP SHA-256 为 `5f2081b8b601c7f84a1cc24a1373feb16dc5120010d181aa59c56bf26b6e3b06`
- IPA SHA-256 为 `b8303d6ac3393f1ce641a5270ac5eb43ec3d30e4605a9d41d79251c01edcaca1`

现有 `DevicePipelineTests.swift:118` 仍有 Swift 6 并发警告。Xcode 另提示未引入 App Intents，跳过相关元数据提取。自动测试使用自拟输入和模拟响应，未连真实中转，也未验证真机 USB、键盘、屏幕布局、假名准确度、速度或日语质量。参见[配置与真机清单](V030_DEVELOPMENT.md)及[60 条练习](V030_JAPANESE_CASES.md)。未合并至 `main`。

## 2026-12-29 · v0.2.4 (8)

[第 16 次完整构建](https://github.com/Xleia/KikuMeet/actions/runs/52445998272/job/162240256635) 通过。来源为 `develop` 的 [83f83ae](https://github.com/Xleia/KikuMeet/commit/83f83ae310aaa36aa17da8c1f02e65ed02f48e77)，使用 `macos-26-intel`、Xcode 26.6 和 iOS 26.5 SDK。尚未合并到 `main`。

| 范围 | 结果 |
|---|---|
| Windows 本地 | 工程与共享 Scheme 一致，Python 测试 9 项通过。Swift 测试在 Actions 执行 |
| Actions 工程及脚本 | 工程、共享 Scheme 和 plist 检查通过，Python 测试 9 项通过 |
| SwiftPM | CoreTests 34 项通过 |
| iPhone 17 Pro Max 模拟器，iOS 26.5 | 48 项通过，0 失败。包含上述 34 项核心测试和 14 项 DevicePipelineTests |
| iPhoneOS Release | 打包、校验和上传成功。下载后复核为 0.2.4 (8)、`com.asakai.practice`、最低 iOS 26.0、arm64 真机、未签名，ZIP 结构和 CRC 均通过 |

[下载 Asakai-unsigned.zip](https://github.com/Xleia/KikuMeet/actions/runs/52445998272/artifacts/18113347704)（2027-01-05 04:18 UTC 到期）。外层 ZIP 与 GitHub 摘要一致，内层 IPA 与包内校验文件一致。`device-validation.txt` 确认使用 `full` 模式及上述代码提交。

| 文件 | 字节数 | SHA-256 |
|---|---:|---|
| Asakai-unsigned.zip | 589,999 | `99100cad2db821f1316073b5af924c8087fd484d6183fe9a37da017cc11ca7cc` |
| Asakai.ipa | 588,811 | `e72dd5fb3bc0ef76c562c19e8b750c5620bcb9f122b7833230f26ae13a2ffcb2` |

编译测试时，`Tests/DevicePipelineTests.swift:118` 的资源准备闭包触发非 Sendable 警告。切换到 Swift 6 语言模式前需处理。日志另有跳过 AppIntents 元数据提取和模拟器启动指标上报失败的提示。未验证 iOS 27 或真机表现，重签安装、音频、离线资源和长会话仍需按[真机验收清单](DEVICE_CHECKLIST.md)实测。

## 2026-12-28 · v0.2.3 (7)

[第 15 次完整构建](https://github.com/Xleia/KikuMeet/actions/runs/52317648210/job/161803975152) 通过。来源为 `develop` 的 `d3e1f6d`，标准 `macos-26-intel` 运行器，Xcode 26.6，iOS 26.5 SDK。最低 iOS 26.0，Bundle ID `com.asakai.practice`。

| 范围 | 结果 |
|---|---|
| 工程及脚本 | 工程、共享 Scheme 和 plist 检查通过。Python 测试 9 项通过 |
| SwiftPM | CoreTests 31 项通过 |
| iPhone 17 Pro Max 模拟器，iOS 26.5 | 共 43 项通过，含上述 31 项核心测试及 12 项 DevicePipelineTests，0 失败 |
| iPhoneOS Release | arm64、iOS device、无代码签名、ZIP 结构及 CRC 校验通过，已上传 |

[下载 Asakai-unsigned.zip](https://github.com/Xleia/KikuMeet/actions/runs/52317648210/artifacts/18060621366)（538,531 字节，2027-01-04 14:55 UTC 到期）。上传日志和 GitHub 产物记录的外层 ZIP SHA-256 一致，为 `0ca26d66615729f19b255761b93d86e9e251ed1299258e160d4399edb4f46276`。内层 IPA 须与包内 `Asakai.ipa.sha256` 核对，见 [README 第 4 节](../README.md)。

日志提示工程未依赖 AppIntents.framework，跳过元数据提取。此轮未覆盖 iOS 27、重签安装、真实麦克风、USB 拔线、断网或 30 分钟连续使用。详见[真机验收清单](DEVICE_CHECKLIST.md)。

### 运行器调度记录

[第 13 次运行](https://github.com/Xleia/KikuMeet/actions/runs/52308591564) 对应 `d2ca0ea`。两次请求 `macos-26` 均在等待运行器约 15 分钟后取消，没有执行构建步骤。后续提交 `d3e1f6d` 增加标准 Intel 和 Xcode 27 选项及模拟器选择测试，保留原部署目标及 Bundle ID。

[第 14 次运行](https://github.com/Xleia/KikuMeet/actions/runs/52314568503) 对应 `d3e1f6d`，使用 `xcode-27`。第 13 次重试和第 14 次的 GitHub 注解均显示托管运行器多次尝试仍未接到任务，并报告服务器内部错误。两次都没有运行 Xcode，不能判断 iOS 27 兼容性。

## 2026-12-28 · v0.2.2 (6)

[第 12 次完整构建](https://github.com/Xleia/KikuMeet/actions/runs/52261806957/job/161626602010) 对应 `281ea07`。工程检查、6 项 Python 测试、29 项核心测试通过。模拟器编译在 `App/AsakaiApp.swift:718` 因 P95 字符串插值缺少右括号而失败。未执行模拟器用例，未生成 IPA。

## 2026-12-28 · v0.2.1 (5)

[第 11 次运行](https://github.com/Xleia/KikuMeet/actions/runs/52253223587) 使用 `full` 模式，来源为 `develop` 的 `0239a0f`。合并提交 `f567496` 与该提交的 Git 文件树均为 `d7b1630bd89237dc8b2c1a736a625dfe861fe396`，可用 `git diff --exit-code 0239a0f f567496` 复核。以下结果来自合并前的[任务日志](https://github.com/Xleia/KikuMeet/actions/runs/52253223587/job/161589171962)。

| 范围 | 结果 |
|---|---|
| 工具链 | Xcode 26.6，iOS 26.5 SDK，最低 iOS 26.0，Bundle ID `com.asakai.practice` |
| 工程与打包脚本 | 工程与 Scheme 一致，plist 校验通过，Python 6 项通过 |
| SwiftPM | CoreTests 22 项，0 失败 |
| iPhone 17 Pro Max 模拟器，iOS 26.5 | 共 27 项，0 失败。含相同的 22 项核心测试和 5 项 DevicePipelineTests |
| iPhoneOS Release | 编译、打包及上传成功。日志确认 arm64、iOS device、无代码签名、ZIP 目录和 CRC 校验通过 |

[Asakai-unsigned 外层 ZIP](https://github.com/Xleia/KikuMeet/actions/runs/52253223587/artifacts/18032153484) 为 445,002 字节，GitHub 记录的 SHA-256 为 `e3a06160ce2b219f1fdaee3f4fe653b8f3ee21d145bf65660d1578952543c745`。产物到期时间为 2027-01-04 08:14 UTC。内层 IPA 请与包内 `Asakai.ipa.sha256` 比较，步骤见 [README 第 4 节](../README.md)。

日志提示模拟器目标匹配多个架构、缺少 AppIntents 依赖而跳过元数据提取，另有一条可用性原因读取失败的消息。测试已完成。模拟器用例使用合成音频或模拟状态，安装、实际语言资源、离线效果和硬件稳定性仍需[真机验收](DEVICE_CHECKLIST.md)。

---

## 2026-12-25 · Asakai v0.1.0 历史记录

以下构建共用 Bundle ID `com.asakai.practice`、版本 `0.1.0`、部署目标 iOS 26.0。下载时认准该次运行里的 **Asakai-unsigned**。工作流保留产物 7 天，以下记录保留提交号和解压后 IPA 的 SHA-256。

### [第 5 次运行](https://github.com/Xleia/Meet_Assistant/actions/runs/51749084752) · 构建号 3 · `6690136`

- [模拟器任务](https://github.com/Xleia/Meet_Assistant/actions/runs/51749084752/job/159977563182)通过。[测试报告](https://github.com/Xleia/Meet_Assistant/actions/runs/51749084752/artifacts/17834491941)中 SwiftPM 通过 15 项，iOS 26.5 的 iPhone 17 Pro Max 模拟器通过 20 项，包含共享的 15 项核心测试。
- 新增 3 项测试。检查快速出字默认开启且普通模式仍提供临时结果，模拟「本日」→「本日中」→「本日中です。」的更新和翻译触发时机，检查过期回调不会污染新会话的诊断数据。
- 用例使用模拟文字与时间戳。系统返回首批文字的耗时、字数和准确率需要按 [D08](DEVICE_CHECKLIST.md) 在真机上对比。真实语音没有固定的两字或三字刷新保证。
- [首次真机打包](https://github.com/Xleia/Meet_Assistant/actions/runs/51749084752/job/159980503463)等待 15 分钟后被 GitHub 取消。GitHub 报告托管运行器多次未能接收任务，未进入编译步骤，未生成 IPA。

### [第 4 次运行](https://github.com/Xleia/Meet_Assistant/actions/runs/51744120456) · 构建号 2 · `3c06965`

此版本保留为快速出字改动前的基准。 从 [Asakai-unsigned](https://github.com/Xleia/Meet_Assistant/actions/runs/51744120456/artifacts/17832264382) 下载外层 ZIP，解压一次，用 SideStore 导入其中的 `Asakai.ipa`。重签后在首页核对 `v0.1.0 (2)`。

| 检查项 | 结果 |
|---|---|
| 构建来源 | `codex/ios-concurrency-validation` 分支，Xcode 26.6 (17F113)，iOS 26.5 SDK |
| [模拟器任务](https://github.com/Xleia/Meet_Assistant/actions/runs/51744120456/job/159961670170) | 通过。SwiftPM 13 项、iPhone 17 Pro Max 模拟器 17 项，均为 0 失败。两者共用 13 项核心测试 |
| [真机打包任务](https://github.com/Xleia/Meet_Assistant/actions/runs/51744120456/job/159967526827) | 通过。Release 包含一个 Asakai.app，arm64、iOS device、最低 iOS 26.0，无代码签名及描述文件 |
| Windows 复检 | 三份 ZIP 的 SHA-256 均与 GitHub 一致。内层 IPA 为 259,486 字节，匹配 `Asakai.ipa.sha256`。CRC、可执行权限、Info.plist、Mach-O 及两份校验报告的内容均通过核对 |
| IPA SHA-256（重签前） | `6e34ec9681699824524d6a76dcf19b92b2f4e973f4408a49c52b260cf85de4ba` |

本次新增 [4 项 iOS 测试](../Tests/DevicePipelineTests.swift)。用合成 PCM 检查双声道电平、静音下限和 48 kHz → 16 kHz 连续转换。用模拟资源状态检查关闭后旧结果不会覆盖重试结果，以及准备失败后可以重试。测试不调用真实麦克风或下载语言资源。

第 3 次运行报告的 Swift 并发警告在本次 [模拟器日志](https://github.com/Xleia/Meet_Assistant/actions/runs/51744120456/artifacts/17832674537) 和 [Release 日志](https://github.com/Xleia/Meet_Assistant/actions/runs/51744120456/artifacts/17832752679) 中均未再出现。项目仍启用完整并发诊断，使用 Swift 5 语言模式。Xcode 仍提示模拟器有多个匹配架构、无 AppIntents 依赖而跳过元数据提取。模拟器还记录了启动性能事件发送失败，用例均执行完毕。

### [第 3 次运行](https://github.com/Xleia/Meet_Assistant/actions/runs/51739405474) · 构建号 1 · `2525e52`

- Xcode 26.6、iOS 26.5 SDK。[模拟器任务](https://github.com/Xleia/Meet_Assistant/actions/runs/51739405474/job/159946563235)通过。SwiftPM 和 iPhone 17 Pro Max 模拟器各执行 13 项核心测试，均为 0 失败。
- [真机打包任务](https://github.com/Xleia/Meet_Assistant/actions/runs/51739405474/job/159953347218)通过。[未签名包](https://github.com/Xleia/Meet_Assistant/actions/runs/51739405474/artifacts/17830684792)内的 IPA 为 261,167 字节。Windows 复核了三个产物 ZIP 的 GitHub 摘要、IPA 校验文件与 `Scripts/validate_ipa.py` 的结果。仅含一个 Asakai.app，arm64、iOS device、无代码签名，Info.plist 与 CRC 检查通过。
- IPA SHA-256 为 `3630f95b5e868f63cc699914bf0d13e2ef3bfcb8b7fc4ce4bb9ed714a8f0d14e`。
- 编译日志报告了并发警告。翻译任务的取消回调与主线程共享了 `TranslationSession`，语言准备也跨隔离域传递该对象。音频转换输入回调捕获了可变的 `consumed` 和 `AVAudioPCMBuffer`。这些警告影响后续迁移到 Swift 6 语言模式。

## 真机验收

完成打包只证明工程能生成 iPhoneOS 可执行文件。重签、安装、设备端资源、离线翻译、音源及 30 分钟稳定性均待按 [D01–D15](DEVICE_CHECKLIST.md) 验证。

---

## 初始 Linux 检查（历史记录）

2026-12-25 创建工程时的原始日志见 [Logs/local-checks.txt](Logs/local-checks.txt)。以下范围仅限该次 Linux 检查，后续 iOS 构建结果见上方。

### 初始环境

- Linux x86_64；Swift 6.2.1；Python 3.13.5；Git 2.47.3。
- 当时的 Linux 环境没有 Xcode、iPhoneOS 或模拟器 SDK，也未连接 iPhone 或 USB 音频硬件。该环境只检查了核心逻辑和工程结构。

### 本地检查结果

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

### 初始设计决定

默认 Bundle ID `com.asakai.practice`（可改，之后保持稳定）；iOS 26.0 部署、Xcode 26.6 固定，Swift 5 language mode + complete concurrency 警告（Swift 6 编译器）。用项目内 Python 生成器代替第三方工程生成工具。Foundation Models 受限生成 ID 并回退固定句库，不能随意生成事实。每个 Speech final phrase 作为稳定单元，部分重叠歧义保守处理，启发式句型分类与音频实时性能仍需实测。详见 [ARCHITECTURE.md](ARCHITECTURE.md)。
