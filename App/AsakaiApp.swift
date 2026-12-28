import SwiftUI
import Translation
import UIKit

@main struct AsakaiApp: App {
    @StateObject private var model = MeetingModel()
    var body: some Scene {
        WindowGroup { MeetingView(model: model) }
    }
}

struct MeetingView: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var diagnostics = false
    @State private var prepareSheet = false
    @State private var history = false
    @AppStorage("meeting.compact") private var compactMeeting = true
    @State private var glossary = false
    var body: some View {
        GeometryReader { geometry in
            // Keep STOP and the source visible while scrolling in normal font sizes.
            if compactMeeting && model.mode == .live && model.phase == .running {
                compactLayout(wide: geometry.size.width >= 650 && !typeSize.isAccessibilitySize)
            } else if typeSize.isAccessibilitySize || geometry.size.height < 240 {
                ScrollView { VStack(alignment: .leading, spacing: 12) { header; mainContent }.padding(16) }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header.padding(.horizontal, 16).padding(.vertical, 8)
                    Divider()
                    ScrollView { mainContent.padding(16).frame(maxWidth: 1200).frame(maxWidth: .infinity) }
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .task { model.refreshResources() }
        .onChange(of: model.phase) { _, new in UIApplication.shared.isIdleTimerDisabled = new == .running }
        .onChange(of: scenePhase) { _, new in
            if new == .background { UIApplication.shared.isIdleTimerDisabled = false; model.background(); prepareSheet = false }
        }
        .sheet(isPresented: $diagnostics) { DiagnosticsView(model: model) }
        .sheet(isPresented: $history) { HistoryView(model: model) }
        .sheet(isPresented: $glossary) { GlossaryView() }
        .sheet(isPresented: $prepareSheet, onDismiss: { model.cancelTranslationPreparation() }) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 14) {
                    Text("日语 → 简体中文").font(.title2.bold())
                    Text("仅准备系统语言资源，不提交任何会议文本。首次下载需网络。")
                    Text(model.translationStatus)
                    if model.preparingTranslation { ProgressView() }
                    if let error = model.translationError { Text(error).foregroundStyle(.orange) }
                    Button("关闭") { prepareSheet = false }.buttonStyle(.bordered)
                    Spacer()
                }.padding()
                .navigationTitle("翻译资源")
                .translationTask(source: AppleTranslation.source, target: AppleTranslation.target,
                                 action: model.prepareTranslation(using:))
            }.presentationDetents([.medium, .large])
        }
    }
    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = model.errorMessage { Text(error).font(.callout).foregroundStyle(.orange).accessibilityLabel("错误：\(error)") }
            if model.mode == .demo { demoPanel }
            else {
                if model.phase == .idle { controls }
                if model.mode == .meter { meterPanel }
                else { livePanel }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack { heading; Spacer(); toolbar }
                VStack(alignment: .leading) { heading; toolbar }
            }
            Picker("模式", selection: Binding(get: { model.mode }, set: { model.switchMode($0) })) {
                ForEach(MeetingModel.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(model.busy)
            Text("\(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion) · v\(model.version)").font(.caption).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { resourceText; Spacer() }
                VStack(alignment: .leading, spacing: 4) { resourceText }
            }
            if model.mode != .demo {
                Text("音源：\(model.phase == .running ? model.audio.input : model.kind.rawValue) · \(model.phase.rawValue)").font(.callout.bold())
            }
        }
    }
    private var heading: some View {
        HStack(spacing: 10) {
            Text("KikuMeet 朝会助手").font(.title2.bold())
            Text(model.mode == .demo ? "模拟 · 未采集" : model.phase.rawValue)
                .font(.caption.bold()).padding(6).background(.thinMaterial, in: Capsule())
        }
    }
    private var toolbar: some View {
        HStack {
            Button("诊断") { diagnostics = true }.buttonStyle(.bordered)
            if model.mode == .live && model.phase == .running {
                Button("精简") { compactMeeting = true }.buttonStyle(.bordered)
            }
            if model.mode != .demo {
                Button("停止", role: .destructive) { model.stop() }
                    .buttonStyle(.borderedProminent).tint(.red).disabled(model.phase == .idle && !model.busy || model.phase == .stopping)
                Button("清空") { model.clear() }.buttonStyle(.bordered)
            }
        }
    }
    private var resourceText: some View {
        Group {
            Text("识别：\(model.speechStatus)")
            Text("翻译：\(model.translationStatus)")
            Text("生成：\(model.modelStatus)")
        }.font(.caption).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("输入", selection: $model.kind) {
                ForEach(InputKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(model.busy)
            Toggle("仅处理自己的练习或明确获准的音源", isOn: $model.authorized).disabled(model.busy)
            if model.mode == .live {
                Toggle("会议精简模式", isOn: $compactMeeting).disabled(model.busy)
                Toggle("中文预翻译（实验）", isOn: $model.quickChinese).disabled(model.busy)
                Text("默认关闭。开启后仅对暂时稳定的日语进行预翻译，可能漏掉句尾否定；正式译文仍等定稿。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("IT 术语词库") { glossary = true }.buttonStyle(.bordered)
                Toggle("日语快速出字", isOn: $model.fastCaptions).disabled(model.busy)
                Text("开启后优先出字，准确率可能降低。中文在日语定稿后翻译。")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("使用设备模型辅助选句（不可用时用固定句库）", isOn: $model.useModel).disabled(model.busy)
            }
            ViewThatFits(in: .horizontal) {
                HStack { resourceButtons }
                VStack(alignment: .leading) { resourceButtons }
            }
            if model.permissionStatus.contains("拒绝") {
                Button("打开系统设置恢复权限") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            Button(model.mode == .meter ? "开始音源测试" : "开始实时字幕") { model.start() }
                .buttonStyle(.borderedProminent).disabled(!model.authorized || model.busy)
            if model.kind == .external { Text("仅接受唯一 USB 输入。断开／切换即停止；不会自动回退内置麦克风。").font(.caption).foregroundStyle(.secondary) }
        }.padding(12).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
    private var resourceButtons: some View {
        Group {
            Button("检查设备资源") { model.refreshResources() }.buttonStyle(.bordered).disabled(model.busy)
            if model.mode == .live {
                Button("准备日语资源") { model.refreshResources(downloadSpeech: true) }.buttonStyle(.bordered).disabled(model.busy)
                Button("准备日中翻译") { prepareSheet = true }.buttonStyle(.bordered).disabled(model.busy)
            }
        }
    }
    private var demoPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("模拟示例（固定文案，不是实际识别或翻译）").font(.callout.bold()).foregroundStyle(.orange)
            caption(japanese: model.demo.japanese, chinese: model.demo.chinese, subtitle: "模拟 · 固定译文")
            candidates(ReplyPolicy.fallback(for: model.demo.japanese), source: "模拟 · 固定句库")
            HStack {
                Button("上一句") { model.demoIndex = (model.demoIndex + DemoLine.lines.count - 1) % DemoLine.lines.count }.buttonStyle(.bordered)
                Text("\(model.demoIndex + 1) / \(DemoLine.lines.count)").font(.caption.monospacedDigit())
                Button("下一句") { model.demoIndex = (model.demoIndex + 1) % DemoLine.lines.count }.buttonStyle(.borderedProminent)
                Spacer()
                Button("检查资源（不采集）") { model.refreshResources() }.buttonStyle(.bordered).disabled(model.busy)
            }
        }
    }
    private var meterPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("实际输入：\(model.audio.input)").font(.title3.bold())
            Text("采样率 \(Int(model.audio.rate)) Hz · \(model.audio.channels) 声道")
            ProgressView(value: max(0, min(1, (model.audio.level + 80) / 80)))
            Text("\(model.audio.level, specifier: "%.1f") dBFS · 全声道 RMS").font(.body.monospacedDigit())
            Text("音源测试仅测量电平，不启动识别、翻译或生成。不会保存音频。") .font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
    private func compactLayout(wide: Bool) -> some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack { compactStatus; Spacer(); compactButtons }
                VStack(alignment: .leading, spacing: 4) { compactStatus; compactButtons }
            }.padding(.horizontal, 12).padding(.vertical, 6)
            Divider()
            if wide {
                HStack(alignment: .top, spacing: 10) {
                    ScrollView { liveCaptionColumn.padding(10).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    ScrollView { liveAnswerColumn.padding(10).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView { livePanel.padding(12) }
            }
        }
    }
    private var compactStatus: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("KikuMeet · 采集中").font(.headline)
            Text(model.audio.input).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
    private var compactButtons: some View {
        HStack(spacing: 8) {
            Button("历史") { history = true }.buttonStyle(.bordered)
            Button("展开") { compactMeeting = false }.buttonStyle(.bordered)
            Button("停止", role: .destructive) { model.stop() }.buttonStyle(.borderedProminent).tint(.red)
        }
    }
    private var livePanel: some View {
        VStack(alignment: .leading, spacing: 12) { liveCaptionColumn; liveAnswerColumn }
    }
    private var liveCaptionColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.transcript.provisional.isEmpty {
                Text("日语听写中 · 可能修正").font(.caption.bold()).foregroundStyle(.secondary)
                Text(model.transcript.provisional).font(.title2.bold()).textSelection(.enabled)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if model.quickChinese {
                    if let preview = model.previewTranslation.chinese {
                        Text("临时中文 · 可能漏掉句尾否定，非最终译文").font(.caption.bold()).foregroundStyle(.orange)
                        Text(preview).font(.title3).foregroundStyle(.orange).textSelection(.enabled)
                    } else {
                        Text("临时中文等待稳定…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                termHints(model.transcript.provisional)
            }
            if let latest = model.transcript.segments.last {
                caption(japanese: latest.japanese, chinese: chinese(latest), subtitle: "最新稳定字幕")
                if model.transcript.provisional.isEmpty { termHints(latest.japanese) }
                if case .failed = latest.translation { Button("重试翻译") { model.retry(latest) }.buttonStyle(.bordered) }
                if !compactMeeting || model.phase != .running {
                    Button("历史字幕（\(model.transcript.segments.count)/12）") { history = true }.buttonStyle(.bordered)
                }
            } else if model.transcript.provisional.isEmpty {
                Text(model.phase == .running ? "等待日语语音…" : "准备资源后开始。").font(.title3).foregroundStyle(.secondary)
            }
            if model.phase == .running {
                Text("\(Int(model.audio.rate)) Hz · \(model.audio.channels) 声道 · \(model.audio.level, specifier: "%.0f") dBFS").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
    private var liveAnswerColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let reply = model.visibleReply {
                HStack {
                    Text(model.replyPin.snapshot == nil ? "回答对应的已定稿问题" : "已锁定回答").font(.caption.bold())
                    Spacer()
                    Button(model.replyPin.snapshot == nil ? "锁定" : "解除锁定") {
                        model.toggleReplyPin()
                    }.buttonStyle(.bordered)
                }
                Text(reply.question).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                candidates(reply.replies, source: reply.source)
            } else {
                Text("等待已定稿的提问／请求…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private func termHints(_ japanese: String) -> some View {
        let matches = ITGlossary.matches(in: japanese)
        if !matches.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("IT 术语提示（不修改字幕）").font(.caption.bold()).foregroundStyle(.secondary)
                ForEach(matches) { entry in
                    Text("\(entry.term)（\(entry.reading)）：\(entry.meaning)").font(.caption)
                }
            }
        }
    }
    private func chinese(_ row: Segment) -> String {
        switch row.translation {
        case .pending: return "翻译中…"
        case .translated(let text): return text
        case .failed(let error): return "翻译未完成：\(error)"
        }
    }
    private func caption(japanese: String, chinese: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(subtitle).font(.caption.bold()).foregroundStyle(.secondary)
            Text(japanese).font(.title2.weight(.semibold)).textSelection(.enabled)
            Divider()
            Text(chinese).font(.title2).foregroundStyle(.primary).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }
    private func candidates(_ replies: [Reply], source: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if replies.isEmpty { Text("陈述句：不显示回答建议").font(.caption).foregroundStyle(.secondary) }
            else {
                Text("回答候选 · \(source) · 请确认事实后照读").font(.caption.bold()).foregroundStyle(.secondary)
                let columns = typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 235), alignment: .top)]
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(replies) { reply in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(reply.kind.rawValue).font(.caption.bold()).foregroundStyle(reply.kind == .confirm ? Color.accentColor : Color.secondary)
                            Text(reply.japanese).font(.headline).textSelection(.enabled)
                            Text(reply.reading).font(.caption).foregroundStyle(.secondary)
                            Text(reply.chinese).font(.callout)
                        }.frame(maxWidth: .infinity, alignment: .topLeading).padding(12).background(.background, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }
}

struct DiagnosticsView: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    private func ms(_ value: Double?) -> String { value.map { String(format: "%.0f ms", $0) } ?? "未测量" }
    var body: some View {
        NavigationStack {
            List {
                Section("资源与权限") {
                    LabeledContent("识别", value: model.speechStatus)
                    LabeledContent("翻译", value: model.translationStatus)
                    LabeledContent("生成", value: model.modelStatus)
                    LabeledContent("麦克风", value: model.permissionStatus)
                    Button("重新检查") { model.refreshResources() }.disabled(model.busy)
                }
                Section("本次日语出字") {
                    let timing = model.transcript.timing
                    LabeledContent("首批日语", value: timing.firstTextCount == 0 ? "未测量" : "\(timing.firstTextCount) 字")
                    LabeledContent("首次出字估算", value: ms(timing.firstTextMS))
                    LabeledContent("临时字幕更新", value: "\(timing.previewCount) 次")
                    LabeledContent("最近两次临时更新间隔", value: ms(timing.lastPreviewGapMS))
                    Text("首次出字从首段音频起点估算。更新间隔只统计同段内的文字变化，包含说话停顿。").font(.caption)
                }
                Section("最近一次耗时（非持久化）") {
                    LabeledContent("日语定稿延迟估算", value: ms(model.transcript.timing.finalLagMS))
                    LabeledContent("翻译", value: ms(model.translationMS))
                    LabeledContent("生成／选句", value: ms(model.generationMS))
                    Text("定稿延迟从片段结束算起，包含音频缓冲与系统调度时间。").font(.caption)
                }
                Section("可恢复错误") {
                    Text(model.errorMessage ?? "音源／识别：无")
                    Text(model.translationError ?? "翻译：无")
                    Text(model.generationError ?? "生成：无")
                }
                Section("隐私") { Text("不写入音频、字幕、上下文或诊断日志。仅在明确开始后采集。离开前台即停止，系统资源可能需联网下载。") }
            }.navigationTitle("诊断").toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
    }
}
struct HistoryView: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(model.transcript.segments.reversed()) { row in
                VStack(alignment: .leading, spacing: 8) {
                    Text(row.japanese).font(.headline).textSelection(.enabled)
                    switch row.translation {
                    case .pending: Text("翻译中…")
                    case .translated(let text): Text(text).textSelection(.enabled)
                    case .failed(let error):
                        Text(error).font(.caption).foregroundStyle(.orange)
                        Button("重试") { model.retry(row) }.buttonStyle(.bordered)
                    }
                }
            }.navigationTitle("最近 12 条").toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
    }
}


struct GlossaryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List(ITGlossary.entries.filter {
                query.isEmpty || $0.term.contains(query) || $0.reading.contains(query) || $0.meaning.contains(query)
            }) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.term).font(.headline)
                    Text(entry.reading).font(.caption).foregroundStyle(.secondary)
                    Text(entry.meaning)
                }
            }
            .navigationTitle("IT 术语词库")
            .searchable(text: $query, prompt: "日语／假名／中文")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
    }
}
