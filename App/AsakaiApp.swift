import SwiftUI
import Translation
import UIKit

@main struct AsakaiApp: App {
    @StateObject private var model = MeetingModel()
    var body: some Scene { WindowGroup { MeetingView(model: model) } }
}

private let appName = "KikuMeet 会议助手"
private let accent = Color(red: 0.15, green: 0.39, blue: 0.92)
private enum Page: String, Hashable { case home, meeting, settings }
private enum Tool: String, Identifiable {
    case quick, resources, history, glossary, meter, demo, diagnostics
    var id: String { rawValue }
}
private func clockText(_ seconds: TimeInterval) -> String {
    let n = Int(max(0, seconds.isFinite ? seconds : 0))
    return String(format: "%02d:%02d:%02d", n/3600, n/60%60, n%60)
}
private func chinese(_ row: Segment) -> String {
    switch row.translation {
    case .pending: return "翻译中…"
    case .translated(let text): return text
    case .failed: return "翻译未完成"
    }
}
private extension View {
    func panel(_ inset: CGFloat = 14) -> some View {
        padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
private struct SizedCaption: View {
    let text: String
    let level: Int
    var weight: Font.Weight = .regular
    @ScaledMetric(relativeTo: .title2) private var base: CGFloat = 19
    var body: some View {
        Text(text).font(.system(size: base * [CGFloat(0.84), 1, 1.18, 1.42][max(0,min(3,level))], weight: weight))
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}
private struct SizePicker: View {
    let title: String
    @Binding var value: Int
    var body: some View {
        Picker(title, selection: $value) {
            Text("小").tag(0); Text("标准").tag(1); Text("大").tag(2); Text("特大").tag(3)
        }
    }
}
struct MeetingView: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var page: Page = .home
    @State private var tool: Tool?
    @State private var confirmStart = false
    @State private var confirmClear = false
    @State private var loaded = false
    @State private var tone: ReplyKind = .confirm
    @State private var follow = HistoryFollowState()
    @AppStorage("v021.input") private var savedInput = InputKind.microphone.rawValue
    @AppStorage("v021.jpFast") private var jpFast = true
    @AppStorage("v021.zhFast") private var zhFast = false
    @AppStorage("v021.replies") private var showReplies = true
    @AppStorage("v021.terms") private var showTerms = true
    @AppStorage("v021.model") private var useModel = true
    @AppStorage("v021.jpSize") private var jpSize = 2
    @AppStorage("v021.zhSize") private var zhSize = 2
    @AppStorage("v021.replySize") private var replySize = 1
    @AppStorage("v021.appearance") private var appearance = "system"

    private var scheme: ColorScheme? { appearance == "dark" ? .dark : appearance == "light" ? .light : nil }
    private var active: Bool { model.phase != .idle }
    private var hasHistory: Bool { !model.transcript.segments.isEmpty }
    private var canStart: Bool { !model.busy && model.speechStatus == "已安装" }
    private var resourceLabel: String {
        if model.checkingResources || model.preparingTranslation { return "正在准备／检查资源" }
        return model.languageReady ? "资源已就绪" : "语言资源待准备"
    }
    private var startHint: String {
        if model.checkingResources || model.preparingTranslation { return "正在准备资源…" }
        if model.speechStatus != "已安装" { return "请先准备日语识别资源" }
        if !model.authorized { return "请先确认音源授权" }
        if model.busy { return "正在处理任务…" }
        return model.translationStatus == "已安装" ? "已准备就绪" : "中文资源未就绪，仍可使用日语字幕"
    }
    var body: some View {
        GeometryReader { geo in
            if MeetingLayoutPolicy.usesLandscape(width: Double(geo.size.width), height: Double(geo.size.height)) {
                landscape(width: geo.size.width)
            } else {
                TabView(selection: $page) {
                    home.tabItem { Label("首页", systemImage: "house") }.tag(Page.home)
                    portraitMeeting.tabItem { Label("会议", systemImage: "captions.bubble") }.tag(Page.meeting)
                    settings.tabItem { Label("设置", systemImage: "gearshape") }.tag(Page.settings)
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground)).tint(accent).preferredColorScheme(scheme)
        .task {
            guard !loaded else { return }
            loaded = true
            if let kind = InputKind(rawValue: savedInput) { model.selectInput(kind) }
            model.fastCaptions = jpFast; model.quickChinese = zhFast
            model.refreshResources()
        }
        .onChange(of: model.phase) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = phase == .running
            if phase == .running { page = .meeting }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                UIApplication.shared.isIdleTimerDisabled = false
                model.background(); tool = nil; confirmStart = false; confirmClear = false
            }
        }
        .onChange(of: model.meetingID) { _, _ in follow.reset(); tone = .confirm }
        .onChange(of: model.visibleReply?.rowID) { _, _ in tone = .confirm }
        .onChange(of: model.visibleReply?.question) { _, _ in tone = .confirm }
        .sheet(item: $tool) { item in toolView(item).preferredColorScheme(scheme).tint(accent) }
        .alert("开始新会议", isPresented: $confirmStart) {
            Button("取消", role: .cancel) {}
            Button(hasHistory ? "确认并清除上一场" : "确认并开始") { model.authorized = true; startNow() }
        } message: {
            Text("请确认有权处理所选音源（\(model.kind.rawValue)）。" + (hasHistory ? "\n开始将清除上一场全部内存字幕和回答。" : "\n只有确认后才会开启采集。"))
        }
        .alert("清空本场字幕？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("停止并清空", role: .destructive) { model.clear() }
        } message: { Text("删除本场字幕及回答，不可恢复。") }
    }
    private func requestStart() {
        guard canStart else { return }
        if hasHistory || !model.authorized { confirmStart = true } else { startNow() }
    }
    private func startNow() {
        guard canStart, model.authorized, scenePhase == .active else { return }
        model.fastCaptions = jpFast; model.quickChinese = zhFast; model.useModel = useModel
        model.start(); page = .meeting
    }
    private var stopButton: some View {
        Button("停止", role: .destructive) { model.stop() }.buttonStyle(.borderedProminent).tint(.red)
            .disabled(model.phase == .idle || model.phase == .stopping)
    }
    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("KikuMeet").font(.largeTitle.bold()); Text("会议助手").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { tool = .quick } label: {
                        Image(systemName: "gearshape").font(.title2).padding(12).background(.regularMaterial, in: Circle())
                    }.accessibilityLabel("快捷设置")
                }
                Button { tool = .resources } label: {
                    HStack {
                        Image(systemName: model.languageReady ? "checkmark.circle.fill" : "exclamationmark.circle")
                        Text(resourceLabel).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("详情").font(.subheadline).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.foregroundStyle(model.languageReady ? Color.green : Color.orange).panel()
                }.buttonStyle(.plain)
                if active {
                    HStack {
                        Text(model.phase.rawValue); Spacer()
                        Button("返回会议") { page = .meeting }.buttonStyle(.bordered)
                        stopButton
                    }.panel()
                }
                Text("选择音源").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                sourceCard(.microphone, title: "手机麦克风", icon: "mic", detail: "接收周围的声音")
                sourceCard(.external, title: "USB 外接输入", icon: "cable.connector", detail: "接收外接设备音频")
                Text("字幕设置").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                speedControls.panel()
                if !active {
                    Toggle("已确认有权处理当前音源", isOn: $model.authorized).font(.subheadline).disabled(model.busy)
                    Button { requestStart() } label: {
                        Label("开始会议", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!canStart || !model.authorized)
                    Text(startHint).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    if model.permissionStatus.contains("拒绝") {
                        Button("打开系统设置恢复权限") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                    if hasHistory { Button("回看上一场（\(model.transcript.segments.count) 条）") { tool = .history } }
                }
                if let error = model.errorMessage { Text(error).font(.footnote).foregroundStyle(.orange) }
            }.padding(16).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
    }
    private func sourceCard(_ kind: InputKind, title: String, icon: String, detail: String) -> some View {
        Button {
            model.selectInput(kind); savedInput = model.kind.rawValue
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).frame(width: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: model.kind == kind ? "checkmark.circle.fill" : "circle")
            }.panel(12).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(model.kind == kind ? accent : Color.clear, lineWidth: 2))
        }.buttonStyle(.plain).disabled(model.busy)
            .accessibilityAddTraits(model.kind == kind ? .isSelected : [])
    }
    private var speedControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $jpFast) {
                VStack(alignment: .leading) { Text("快速日语字幕"); Text("边听边出字，可能修正").font(.caption).foregroundStyle(.secondary) }
            }
            Divider()
            Toggle(isOn: $zhFast) {
                VStack(alignment: .leading) { Text("快速中文翻译（实验）"); Text("临时译文可能遗漏句尾否定").font(.caption).foregroundStyle(.secondary) }
            }
        }.disabled(model.busy)
    }
    private func header(_ wide: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(wide ? appName : "实时会议").font(wide ? .headline : .title2.bold()).lineLimit(1).minimumScaleFactor(0.65)
                HStack(spacing: 5) {
                    Circle().fill(model.phase == .running ? Color.green : Color.secondary).frame(width: 7, height: 7)
                    Text(model.phase.rawValue).font(.caption).foregroundStyle(.secondary)
                    if !wide && model.phase == .running { Text("· \(model.kind.rawValue)").font(.caption).foregroundStyle(.secondary) }
                }
            }
            Spacer(minLength: 4)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(clockText(model.elapsed)).font(.subheadline.monospacedDigit())
            }
            if !wide { Button { tool = .history } label: { Image(systemName: "clock.arrow.circlepath") }.accessibilityLabel("全部历史") }
            if active { stopButton } else { Button("开始") { requestStart() }.buttonStyle(.borderedProminent).disabled(!canStart) }
        }.padding(.horizontal, 12).padding(.vertical, 7).background(Color(uiColor: .secondarySystemGroupedBackground))
    }
    @ViewBuilder private var errors: some View {
        if let error = model.errorMessage { Text(error).font(.caption).foregroundStyle(.orange).padding(.horizontal, 10) }
        if !active && !canStart {
            Text(model.busy ? "正在处理任务…" : "请竖屏打开资源详情，准备日语识别资源。").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10)
        }
    }
    private var portraitMeeting: some View {
        VStack(spacing: 0) {
            header(false); Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    errors
                    if model.transcript.provisional.isEmpty, let previous = model.transcript.segments.dropLast().last {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("上一句").font(.caption)
                            Text(previous.japanese).font(.subheadline)
                            Text(chinese(previous)).font(.subheadline)
                        }.foregroundStyle(.secondary).panel(12)
                    }
                    captions
                    if showReplies { replies }
                    if showTerms { terms }
                    if hasHistory {
                        HStack {
                            Button("全部历史（\(model.transcript.segments.count) 条）") { tool = .history }
                            Spacer()
                            Button("清空", role: .destructive) { confirmClear = true }
                        }.font(.footnote).panel(12)
                    }
                }.padding(12)
            }
        }
    }
    private func landscape(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            header(true); errors; Divider()
            HStack(alignment: .top, spacing: 8) {
                HistoryFeed(model: model, jpSize: max(0,jpSize-1), zhSize: max(0,zhSize-1), follow: $follow)
                    .frame(width: max(1,width*0.43-8))
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        captions
                        if showReplies { replies }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxWidth: .infinity)
            }.padding(.horizontal, 4).padding(.bottom, 4)
        }
    }
    private var captions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.transcript.provisional.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("当前日语 · 听写中，可能修正").font(.caption.bold()).foregroundStyle(.secondary)
                    SizedCaption(text: model.transcript.provisional, level: jpSize, weight: .semibold)
                    if model.quickChinese {
                        Divider()
                        Text("临时中文 · 非正式译文，可能遗漏否定").font(.caption.bold()).foregroundStyle(.orange)
                        if let text = model.previewTranslation.chinese { SizedCaption(text: text, level: zhSize).foregroundStyle(.orange) }
                        else { Text("等待稳定…").font(.caption).foregroundStyle(.secondary) }
                    }
                }.panel()
            }
            if let latest = model.transcript.segments.last {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(model.transcript.provisional.isEmpty ? "当前日语" : "最新定稿日语").font(.caption.bold()).foregroundStyle(accent)
                        Spacer(); Text("已定稿").font(.caption).foregroundStyle(.secondary)
                    }
                    SizedCaption(text: latest.japanese, level: jpSize, weight: .semibold)
                    Divider()
                    Text("中文翻译").font(.caption.bold()).foregroundStyle(.secondary)
                    SizedCaption(text: chinese(latest), level: zhSize, weight: .medium)
                    if case .failed(let error) = latest.translation {
                        Text(error).font(.caption).foregroundStyle(.orange)
                        Button("重试翻译") { model.retry(latest) }
                    }
                }.panel()
            } else if model.transcript.provisional.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(active ? "等待日语语音…" : "开始会议后显示双语字幕").font(.title3)
                    Text(active ? "识别中的日语会先显示。" : "旋转只切换界面，不会自动收音。").font(.caption).foregroundStyle(.secondary)
                }.panel()
            }
        }
    }
    private var replies: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("建议回答").font(.headline); Spacer()
                if model.visibleReply != nil {
                    Button { model.toggleReplyPin() } label: {
                        Label(model.replyPin.snapshot == nil ? "锁定" : "解除锁定", systemImage: model.replyPin.snapshot == nil ? "pin" : "lock.fill").font(.caption)
                    }.buttonStyle(.bordered)
                }
            }
            if let reply = model.visibleReply {
                Text(model.replyPin.snapshot == nil ? "对应问题" : "已锁定的原问题").font(.caption).foregroundStyle(.secondary)
                Text(reply.question).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                Picker("回答类型", selection: $tone) {
                    Text("待确认").tag(ReplyKind.confirm); Text("肯定").tag(ReplyKind.yes); Text("婉拒").tag(ReplyKind.no)
                }.pickerStyle(.segmented)
                if let selected = reply.replies.first(where: { $0.kind == tone }) ?? reply.replies.first {
                    VStack(alignment: .leading, spacing: 7) {
                        SizedCaption(text: selected.japanese, level: replySize, weight: .semibold)
                        Text(selected.reading).font(.caption).foregroundStyle(.secondary)
                        Divider(); Text(selected.chinese).font(.subheadline)
                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                    Text(tone == .confirm ? "事实不明时优先使用待确认回答。" : "仅在实际情况成立时照读。").font(.caption).foregroundStyle(.secondary)
                }
            } else { Text("等待已定稿的提问或请求…").font(.subheadline).foregroundStyle(.secondary) }
        }.panel()
    }
    @ViewBuilder private var terms: some View {
        let text = model.transcript.provisional.isEmpty ? (model.transcript.segments.last?.japanese ?? "") : model.transcript.provisional
        let entries = ITGlossary.matches(in: text)
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("IT 术语提示").font(.headline)
                ForEach(entries) { entry in Text("\(entry.term)（\(entry.reading)）：\(entry.meaning)").font(.caption) }
            }.panel()
        }
    }
    private var appearancePicker: some View {
        Picker("外观", selection: $appearance) {
            Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark")
        }
    }
    private var settings: some View {
        NavigationStack {
            Form {
                if active { Section { HStack { Text("会议仍在进行"); Spacer(); stopButton } } }
                Section("字幕与显示") {
                    SizePicker(title: "日语字号", value: $jpSize)
                    SizePicker(title: "中文字号", value: $zhSize)
                    SizePicker(title: "回答字号", value: $replySize)
                    appearancePicker
                    LabeledContent("横屏布局", value: "自动双栏字幕")
                }
                Section("字幕速度") { speedControls }
                Section("回答助手") {
                    Toggle("显示回答建议", isOn: $showReplies)
                    LabeledContent("回答方式", value: useModel && model.modelStatus.hasPrefix("可用") ? "设备端选句" : "固定话术")
                    if model.modelStatus.hasPrefix("可用") { Toggle("智能选句", isOn: $useModel).disabled(model.busy) }
                    else { Text("Apple 智能暂不可用；固定话术仍可使用。").font(.caption).foregroundStyle(.secondary) }
                    Toggle("显示 IT 术语（竖屏）", isOn: $showTerms)
                    Button("IT 术语词库") { tool = .glossary }
                }
                Section("设备与工具") {
                    Button("语言资源管理") { tool = .resources }
                    Button("音源测试") { tool = .meter }.disabled(model.busy)
                    Button("模拟演示") { tool = .demo }.disabled(model.busy)
                    Button("性能诊断") { tool = .diagnostics }
                    Button("本场全部历史") { tool = .history }
                    Button("停止并清空本场字幕", role: .destructive) { confirmClear = true }.disabled(!hasHistory && !active)
                }
                Section("关于") {
                    LabeledContent("软件", value: appName); LabeledContent("版本", value: model.version)
                    Text("本场字幕仅保存在内存，不自动写文件或上传。完全退出 App 后不保证保留。").font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("设置")
        }
    }
    private var quick: some View {
        NavigationStack {
            Form {
                Section("字幕速度") { speedControls }
                Section("辅助显示") {
                    Toggle("显示回答建议", isOn: $showReplies)
                    Toggle("显示 IT 术语（竖屏）", isOn: $showTerms)
                }
                Section("显示效果") {
                    SizePicker(title: "双语字号", value: Binding(get: { jpSize }, set: { jpSize = $0; zhSize = $0 }))
                    appearancePicker
                    SizedCaption(text: "おはようございます。", level: jpSize)
                    SizedCaption(text: "大家早上好。", level: zhSize)
                }
            }.navigationTitle("快捷设置").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { tool = nil } } }
        }.presentationDetents([.large]).presentationDragIndicator(.visible)
    }
    @ViewBuilder private func toolView(_ item: Tool) -> some View {
        switch item {
        case .quick: quick
        case .resources: Resources(model: model)
        case .history: HistorySheet(model: model, jpSize: jpSize, zhSize: zhSize)
        case .glossary: GlossaryView()
        case .diagnostics: DiagnosticsView(model: model)
        case .meter: MeterTool(initial: model.kind)
        case .demo: DemoTool()
        }
    }
}

private struct HistoryFeed: View {
    @ObservedObject var model: MeetingModel
    let jpSize: Int
    let zhSize: Int
    @Binding var follow: HistoryFollowState
    @State private var position = ScrollPosition(idType: UUID.self)
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("历史字幕").font(.headline); Spacer()
                Text("\(model.transcript.segments.count) 条").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.padding(.horizontal, 8).padding(.top, 8)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(model.transcript.segments) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(clockText(Double(row.span.start)/1_000_000)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            SizedCaption(text: row.japanese, level: jpSize, weight: .medium)
                            SizedCaption(text: chinese(row), level: zhSize).foregroundStyle(.secondary)
                            if case .failed = row.translation { Button("重试") { model.retry(row) }.font(.caption) }
                        }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(row.id == model.transcript.segments.last?.id ? accent.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .id(row.id)
                        Divider()
                    }
                    if model.transcript.segments.isEmpty { Text("本场的定稿字幕会依次显示在这里。").font(.caption).padding(8) }
                }.scrollTargetLayout().padding(.horizontal, 6)
            }.scrollPosition($position, anchor: .top)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting || phase == .decelerating { follow.userScrolled() }
                }
                .onAppear { if follow.following { position.scrollTo(edge: .bottom) } }
                .onChange(of: model.transcript.segments.last) { _, _ in if follow.following { position.scrollTo(edge: .bottom) } }
                .onChange(of: model.meetingID) { _, _ in follow.reset(); position.scrollTo(edge: .bottom) }
            Divider()
            HStack {
                Text(follow.following ? "自动跟随" : "正在回看").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { follow.goToLatest(); position.scrollTo(edge: .bottom) } label: {
                    Label("回到最新", systemImage: "arrow.down.to.line").font(.caption)
                }.buttonStyle(.bordered)
            }.padding(.horizontal, 8).padding(.bottom, 6)
        }.background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
private struct HistorySheet: View {
    @ObservedObject var model: MeetingModel
    let jpSize: Int
    let zhSize: Int
    @State private var follow = HistoryFollowState()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            HistoryFeed(model: model, jpSize: jpSize, zhSize: zhSize, follow: $follow).padding(8)
                .navigationTitle("本场全部历史").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
    }
}
private struct Resources: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @State private var preparing = false
    var body: some View {
        NavigationStack {
            Form {
                Section("语言资源") {
                    LabeledContent("日语识别", value: model.speechStatus)
                    LabeledContent("中文翻译", value: model.translationStatus)
                    if model.speechStatus != "已安装" { Button("准备日语资源") { model.refreshResources(downloadSpeech: true) }.disabled(model.busy) }
                    if model.translationStatus != "已安装" { Button("准备日中翻译") { preparing = true }.disabled(model.busy) }
                    Button("重新检查") { model.refreshResources() }.disabled(model.busy)
                }
                Section("回答与权限") {
                    LabeledContent("Apple Intelligence", value: model.modelStatus)
                    LabeledContent("麦克风", value: model.permissionStatus)
                    Text("首次下载需要网络。生成模型不可用不影响基础字幕与固定话术。").font(.footnote)
                }
                if let error = model.translationError { Text(error).foregroundStyle(.orange) }
            }.navigationTitle("语言资源").toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .sheet(isPresented: $preparing, onDismiss: { model.cancelTranslationPreparation() }) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("日语 → 简体中文").font(.title2.bold())
                        Text("仅准备系统语言资源，不提交会议文本。首次下载需网络。")
                        Text(model.translationStatus)
                        if model.preparingTranslation { ProgressView() }
                        if let error = model.translationError { Text(error).foregroundStyle(.orange) }
                        Button("关闭") { preparing = false }.buttonStyle(.bordered); Spacer()
                    }.padding().navigationTitle("翻译资源")
                    .translationTask(source: AppleTranslation.source, target: AppleTranslation.target, action: model.prepareTranslation(using:))
                }.presentationDetents([.medium, .large])
            }
        }
    }
}
private struct MeterTool: View {
    let initial: InputKind
    @StateObject private var meter = MeetingModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    var body: some View {
        NavigationStack {
            Form {
                Section("输入") {
                    Picker("音源", selection: Binding(get: { meter.kind }, set: { meter.selectInput($0) })) {
                        ForEach(InputKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.disabled(meter.busy)
                    Toggle("已确认有权处理当前音源", isOn: $meter.authorized).disabled(meter.busy)
                    if meter.phase == .idle { Button("开始音源测试") { meter.start() }.disabled(!meter.authorized || meter.busy) }
                    else { Button("停止", role: .destructive) { meter.stop() } }
                }
                Section("实际输入") {
                    Text(meter.audio.input)
                    Text("\(Int(meter.audio.rate)) Hz · \(meter.audio.channels) 声道")
                    ProgressView(value: max(0,min(1,(meter.audio.level+80)/80)))
                    Text("\(meter.audio.level, specifier: "%.1f") dBFS · RMS")
                    Text("只测音量，不识别、不保存音频。").font(.caption)
                }
                if let error = meter.errorMessage { Text(error).foregroundStyle(.orange) }
                if meter.permissionStatus.contains("拒绝") {
                    Button("打开系统设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                }
            }.navigationTitle("音源测试")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { meter.stop(); dismiss() } } }
        }.onAppear { meter.switchMode(.meter); meter.selectInput(initial) }
            .onDisappear { meter.stop() }
            .onChange(of: scenePhase) { _, phase in if phase == .background { meter.background() } }
    }
}
private struct DemoTool: View {
    @State private var index = 1
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("模拟 · 固定文案，不使用麦克风").font(.caption.bold()).foregroundStyle(.orange)
                    let demo = DemoLine.lines[index]
                    VStack(alignment: .leading, spacing: 8) {
                        Text(demo.japanese).font(.title2.bold()); Divider(); Text(demo.chinese).font(.title3)
                    }.panel()
                    ForEach(ReplyPolicy.fallback(for: demo.japanese)) { reply in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(reply.kind.rawValue).font(.caption); Text(reply.japanese).font(.headline)
                            Text(reply.reading).font(.caption); Text(reply.chinese)
                        }.panel()
                    }
                    HStack {
                        Button("上一句") { index = (index+DemoLine.lines.count-1)%DemoLine.lines.count }
                        Spacer(); Text("\(index+1) / \(DemoLine.lines.count)"); Spacer()
                        Button("下一句") { index = (index+1)%DemoLine.lines.count }
                    }.buttonStyle(.bordered)
                }.padding()
            }.navigationTitle("模拟演示").toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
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
