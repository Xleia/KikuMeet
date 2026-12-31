import SwiftUI
import AVFoundation
import Translation
import UIKit

@main struct AsakaiApp: App {
    @StateObject private var model = MeetingModel()
    var body: some Scene { WindowGroup { MeetingView(model: model) } }
}

private let appName = "KikuMeet 会议助手"
let brand = Color(red: 0, green: 0.46, blue: 0.41)
let accent = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.40, green: 0.87, blue: 0.78, alpha: 1)
        : UIColor(red: 0, green: 0.42, blue: 0.39, alpha: 1)
})
let canvas = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.06, green: 0.10, blue: 0.13, alpha: 1)
        : UIColor(red: 0.945, green: 0.96, blue: 0.96, alpha: 1)
})
let surface = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 0.10, green: 0.15, blue: 0.18, alpha: 1)
        : .white
})
private enum Page: String, Hashable { case home, meeting, settings }
private enum CaptionLanguage: String, CaseIterable, Hashable {
    case both = "双语", japanese = "仅日语", chinese = "仅中文"
    var showsJapanese: Bool { self != .chinese }
    var showsChinese: Bool { self != .japanese }
}
private enum Tool: String, Identifiable {
    case quick, resources, history, glossary, meter, demo, diagnostics, ai, phrases, preparation, report
    case saveMeeting, archive, digest, exportMeeting
    var id: String { rawValue }
}
func clockText(_ seconds: TimeInterval) -> String {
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
            .background(surface, in: RoundedRectangle(cornerRadius: 16))
    }
}
private struct SizedCaption: View {
    let text: String
    let level: Int
    var weight: Font.Weight = .regular
    var selectable = true
    @ScaledMetric(relativeTo: .title2) private var base: CGFloat = 19
    var body: some View {
        let label = Text(text).font(.system(size: base * [CGFloat(0.84), 1, 1.18, 1.42][max(0,min(3,level))], weight: weight))
            .fixedSize(horizontal: false, vertical: true)
        if selectable { label.textSelection(.enabled) }
        else { label.textSelection(.disabled) }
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
// Audio meters publish independently of caption changes. Only match newly displayed text.
private struct GlossaryHints: View, Equatable {
    let text: String
    let custom: Data
    var body: some View {
        let entries = ITGlossary.matches(in: text, custom: ITGlossary.decode(custom))
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("IT 术语提示").font(.headline)
                ForEach(entries) { entry in
                    Text(entry.displayName + " · " + entry.meaning).font(.subheadline).textSelection(.enabled)
                }
            }.panel()
        }
    }
}

struct MeetingView: View {
    @ObservedObject var model: MeetingModel
    @ObservedObject private var assistant: MeetingAssistant
    init(model: MeetingModel) {
        self.model = model
        self.assistant = model.assistant
        self.writer = model.writer
    }
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var writer: ExpressionModel
    @State private var expanded = false
    @State private var reading = false
    @State private var softKeyboard = false
    @State private var usbStatus = "连接待确认，请测试音源"
    @State private var dragStart: Double?
    @AppStorage("v030.wide") private var wideRatio = 0.50
    @AppStorage("v030.tall") private var tallRatio = 0.55
    @AppStorage("v030.history") private var historySize = 0
    @State private var page: Page = .home
    @State private var tool: Tool?
    @State private var confirmStart = false
    @State private var confirmClear = false
    @State private var loaded = false
    @State private var tone: ReplyKind = .confirm
    @State private var follow = HistoryFollowState()
    @AppStorage("v021.input") private var savedInput = InputKind.microphone.rawValue
    @AppStorage("v021.jpFast") private var jpFast = true
    @AppStorage("v043.terminology") private var terminology = false
    @AppStorage("v021.zhFast") private var zhFast = false
    @AppStorage("v021.replies") private var showReplies = true
    @AppStorage("v021.terms") private var showTerms = true
    @AppStorage("v021.model") private var useModel = true
    @AppStorage("v021.jpSize") private var jpSize = 2
    @AppStorage("v021.zhSize") private var zhSize = 2
    @AppStorage("v021.replySize") private var replySize = 1
    @AppStorage("v021.appearance") private var appearance = "system"
    @AppStorage("v022.captionLanguage") private var captionLanguage: CaptionLanguage = .both
    @AppStorage("v022.customGlossary") private var customGlossary = Data()

    private var scheme: ColorScheme? { appearance == "dark" ? .dark : appearance == "light" ? .light : nil }
    private var active: Bool { model.phase != .idle }
    private var hasHistory: Bool { model.meetingStartedAt != nil || !model.transcript.segments.isEmpty }
    private var canStart: Bool { model.canStart }
    private var startHint: String {
        if model.checkingResources || model.preparingTranslation { return "正在准备资源…" }
        if !model.speechStatus.isReady { return "请先准备日语识别资源" }
        if !model.authorized { return "请先确认音源授权" }
        if model.busy { return "正在处理任务…" }
        return model.translationStatus.isReady ? "已准备就绪" : "中文资源未就绪，仍可使用日语字幕"
    }
    private var meetingLayout: some View {
        GeometryReader { geo in
            if MeetingLayoutPolicy.usesLandscape(width: Double(geo.size.width), height: Double(geo.size.height)) {
                workspace(wide: true)
            } else {
                TabView(selection: $page) {
                    home.tabItem { Label("首页", systemImage: "house") }.tag(Page.home)
                    workspace(wide: false).tabItem { Label("会议", systemImage: "captions.bubble") }.tag(Page.meeting)
                    settings.tabItem { Label("设置", systemImage: "gearshape") }.tag(Page.settings)
                }
            }
        }
        .background(canvas).tint(accent).preferredColorScheme(scheme)
    }

    private var meetingLifecycle: some View {
        meetingLayout
            .task {
                guard !loaded else { return }
                loaded = true
                if let kind = InputKind(rawValue: savedInput) { model.selectInput(kind) }
                model.fastCaptions = jpFast; model.quickChinese = zhFast
                model.terminology = terminology
                model.refreshResources()
            }
            .onChange(of: terminology) { _, enabled in
                model.terminology = enabled
                model.refreshResources()
            }
            .onChange(of: model.phase) { _, phase in
                UIApplication.shared.isIdleTimerDisabled = scenePhase == .active && (phase == .running || reading)
                if phase == .running { page = .meeting }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    model.foreground()
                    UIApplication.shared.isIdleTimerDisabled = reading || model.phase == .running
                    refreshUSB()
                }
                if phase == .background {
                    reading = false; softKeyboard = false
                    UIApplication.shared.isIdleTimerDisabled = false
                    model.background()
                    if model.historyCorrection == nil { tool = nil }
                    confirmStart = false; confirmClear = false
                }
            }
    }

    private var assistantObservers: some View {
        meetingLifecycle
            .onChange(of: assistant.count) { _, _ in writer.cancel() }
            .onChange(of: assistant.preference) { _, _ in writer.cancel() }
            .onChange(of: assistant.useBuiltIns) { _, _ in assistant.cancelReport(); writer.cancel() }
            .onChange(of: customGlossary) { _, _ in assistant.cancelReport(); assistant.invalidateAnswer(); writer.cancel() }
            .onChange(of: writer.style) { _, _ in assistant.invalidateAnswer() }
            .onChange(of: writer.speed) { _, _ in assistant.invalidateAnswer() }
    }

    private var readingControls: some View {
        assistantObservers
            .onChange(of: model.meetingID) { _, _ in
                follow.reset(); tone = .confirm; reading = false; expanded = false
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                if let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                    softKeyboard = frame.height > 110
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in softKeyboard = false }
            .onChange(of: reading) { _, value in
                UIApplication.shared.isIdleTimerDisabled = scenePhase == .active && (value || model.phase == .running)
            }
            .fullScreenCover(isPresented: $reading) {
                if let version = writer.current?.version {
                    ExpressionReader(meeting: model, version: version).preferredColorScheme(scheme).tint(accent)
                }
            }
    }

    var body: some View {
        readingControls
            .onChange(of: model.visibleReply?.rowID) { _, _ in tone = .confirm }
            .onChange(of: model.visibleReply?.question) { _, _ in tone = .confirm }
            .sheet(item: $tool) { item in toolView(item).preferredColorScheme(scheme).tint(accent) }
            .sheet(item: $model.correction) { edit in CaptionEditor(model: model, edit: edit).preferredColorScheme(scheme).tint(accent) }
            .alert("开始新会议", isPresented: $confirmStart) {
                Button("取消", role: .cancel) {}
                Button(hasHistory || writer.hasWork ? "确认并开始新会议" : "确认并开始") { model.authorized = true; startNow() }
            } message: {
                Text("请确认有权处理所选音源（\(model.kind.rawValue)）。" + (hasHistory || writer.hasWork ? "\n成功开始后将清除之前的字幕、回答、草稿和生成记录。启动失败会保留上一场。" : "\n只有确认后才会开启采集。"))
            }
            .alert("清空本场字幕？", isPresented: $confirmClear) {
                Button("取消", role: .cancel) {}
                Button("结束并清空", role: .destructive) { model.clear() }
            } message: { Text("删除本场临时字幕、回答、会前准备、汇报、草稿和生成记录。保留已保存的会议和收藏。") }
    }

    private func requestStart() {
        guard canStart else { return }
        if hasHistory || writer.hasWork || !model.authorized { confirmStart = true } else { startNow() }
    }
    private func startNow() {
        guard canStart, model.authorized, scenePhase == .active else { return }
        model.fastCaptions = jpFast; model.quickChinese = zhFast; model.useModel = useModel
        model.start(); page = .meeting
    }
    private var meetingControls: some View { MeetingControls(model: model) }
    private var startControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { model.authorized.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: model.authorized ? "checkmark.square.fill" : "square")
                        .font(.title2).foregroundStyle(accent)
                    Text("已确认有权处理当前音源").font(.subheadline)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(model.busy)
                .accessibilityValue(model.authorized ? "已勾选" : "未勾选")
            Button { requestStart() } label: {
                Label("开始会议", systemImage: "play.fill").font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.borderedProminent).tint(brand).buttonBorderShape(.roundedRectangle(radius: 17))
                .disabled(!canStart || !model.authorized)
            Text(canStart && model.authorized && model.languageReady ? "默认不保存，结束后可手动保存本场字幕" : startHint)
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            if model.permissionStatus == .denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: { Text("打开系统设置恢复权限").frame(minHeight: 44) }
            }
            if hasHistory {
                HStack {
                    Button { tool = .history } label: {
                        Text("回看上一场（\(model.transcript.segments.count) 条）").frame(minHeight: 44)
                    }
                    if model.canSaveMeeting {
                        Spacer()
                        Button("保存本场") { tool = .saveMeeting }.frame(minHeight: 44)
                    }
                }
                if model.canSaveMeeting {
                    Button { tool = .digest } label: {
                        Label("会议摘要与待办", systemImage: "text.badge.checkmark")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    Button { tool = .exportMeeting } label: {
                        Label("导出会议", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
            }
        }
    }
    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "waveform").font(.title.bold()).foregroundStyle(accent)
                        .frame(width: 36, height: 44)
                        .accessibilityHidden(true)
                    Text("KikuMeet").font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    Spacer()
                    Button { page = .settings } label: {
                        Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44)
                            .foregroundStyle(.primary).background(surface, in: Circle())
                    }.accessibilityLabel("设置")
                }.padding(.bottom, 6)
                Text("会议准备").font(.largeTitle.bold())
                sourceSummary
                if active {
                    HStack {
                        Text(model.status); Spacer()
                        Button("返回会议") { page = .meeting }.buttonStyle(.bordered)
                        meetingControls
                    }.panel()
                }
                PreparationCard(assistant: assistant, edit: { tool = .preparation }, openReport: { tool = .report })
                    .disabled(model.phase == .preparing || model.phase == .resuming || model.phase == .stopping)
                ResourceSummary(meeting: model, writer: writer, resources: { tool = .resources }, ai: { tool = .ai })
                    .id(tool?.rawValue ?? "home")
                if !active {
                    startControls
                    Button { tool = .archive } label: {
                        Label("已保存的会议", systemImage: "lock.doc")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                if let error = model.errorMessage { Text(error).font(.footnote).foregroundStyle(.orange) }
            }.padding(18).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }.background(canvas)
    }
    private var sourceSummary: some View {
        HStack(spacing: 12) {
            Menu {
                ForEach(InputKind.allCases, id: \.self) { kind in
                    Button(kind.rawValue) { model.selectInput(kind); savedInput = model.kind.rawValue }
                }
            } label: {
                HStack {
                    Image(systemName: model.kind == .external ? "cable.connector" : "mic.fill")
                        .font(.title2).frame(width: 42, height: 44).background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Text(model.kind.rawValue).font(.headline)
                            Image(systemName: "chevron.down").font(.caption2.bold())
                        }
                        Text(sourceDetail).font(.caption).lineLimit(2)
                    }
                }
            }.disabled(model.busy)
            Spacer(minLength: 0)
            Button { tool = .meter } label: {
                Label("测试音源", systemImage: "waveform").font(.subheadline.bold())
                    .padding(.horizontal, 8).frame(minHeight: 44)
                    .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
            }.disabled(model.busy)
        }.buttonStyle(.plain).foregroundStyle(.white).padding(16)
            .background(LinearGradient(colors: [brand, Color(red: 0, green: 0.34, blue: 0.31)],
                                       startPoint: .trailing, endPoint: .leading), in: RoundedRectangle(cornerRadius: 20))
            .onAppear { refreshUSB() }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in refreshUSB() }
    }
    private var sourceDetail: String {
        if model.phase == .running { return model.backgroundCapture ? "采集中 · 允许后台" : "正在采集" }
        if model.phase == .paused { return "已暂停 · 继续时核验原音源" }
        if model.kind == .microphone { return "接收周围的声音" }
        return usbStatus
    }
    private func refreshUSB() {
        guard let inputs = AVAudioSession.sharedInstance().availableInputs else {
            usbStatus = "连接待确认，请测试音源"
            return
        }
        let devices = inputs.filter { $0.portType == .usbAudio }
        usbStatus = devices.count == 1 ? "已检测到 · " + devices[0].portName :
            (devices.isEmpty ? "未检测到，请测试音源" : "检测到多个 USB 输入")
    }
    private var speedControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $jpFast) {
                VStack(alignment: .leading) { Text("快速日语字幕"); Text("边听边出字，可能修正").font(.caption).foregroundStyle(.secondary) }
            }.disabled(terminology)
            Divider()
            Toggle(isOn: $terminology) {
                VStack(alignment: .leading) {
                    Text("IT 术语增强（实验）")
                    Text("暂停速度优先，结合本轮相邻字幕和词库排列候选。点铅笔预览，不自动改字。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            Toggle(isOn: $zhFast) {
                VStack(alignment: .leading) { Text("快速中文翻译（实验）"); Text("临时译文可能遗漏句尾否定").font(.caption).foregroundStyle(.secondary) }
            }
        }.tint(brand).disabled(model.busy)
    }
    private var phaseLabel: some View {
        HStack(spacing: 4) {
            if model.backgroundCapture {
                Image(systemName: "lock.fill").font(.caption2).accessibilityLabel("本场允许后台采集")
            } else {
                Circle().fill(model.phase == .running ? accent : Color.secondary).frame(width: 8, height: 8)
            }
            Text(model.status).font(.subheadline.weight(.medium))
                .foregroundStyle(model.phase == .running ? accent : Color.secondary).lineLimit(1)
        }
    }
    private func header(_ wide: Bool) -> some View {
        HStack(spacing: 9) {
            if wide {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        Label("KikuMeet", systemImage: "waveform").font(.headline)
                        phaseLabel
                        if model.phase == .running { Text(model.kind.rawValue).font(.footnote).foregroundStyle(.secondary) }
                    }.fixedSize(horizontal: true, vertical: false)
                    HStack { Text("KikuMeet").font(.headline); phaseLabel }.fixedSize(horizontal: true, vertical: false)
                    phaseLabel
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text("实时会议").font(.title2.bold()).lineLimit(1)
                    HStack(spacing: 5) {
                        phaseLabel
                        if model.phase == .running { Text("· \(model.kind.rawValue)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            Spacer(minLength: 4)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(clockText(model.elapsed)).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            }.layoutPriority(1)
            if wide && showReplies && assistant.question != nil && !softKeyboard {
                Button { tool = .phrases } label: {
                    Image(systemName: assistant.answer == nil ? "questionmark.bubble" : "bubble.left.and.text.bubble.right.fill")
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("回答当前问题")
            }
            meetingTools
            if active { meetingControls }
            else {
                Button { requestStart() } label: { Text("开始").frame(minWidth: 44, minHeight: 32) }
                    .buttonStyle(.borderedProminent).tint(brand).disabled(!canStart)
            }
        }.padding(.horizontal, 10).padding(.vertical, wide ? 3 : 6)
            .background(canvas)
    }
    @ViewBuilder private var errors: some View {
        if let error = model.errorMessage { Text(error).font(.caption).foregroundStyle(.orange).padding(.horizontal, 10) }
        if model.phase == .paused && model.errorMessage == nil {
            Text("采集已暂停，可继续写作。点「继续」重新核验原音源。")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10)
        }
        if !active && !canStart {
            Text(model.busy ? "正在处理任务…" : "请竖屏打开资源详情，准备日语识别资源。").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10)
        }
    }
    private var meetingTools: some View {
        Menu {
            Button("会前准备") { tool = .preparation }
            if !assistant.preparation.topics.isEmpty { Button("日语汇报") { tool = .report } }
            Button("快捷设置 · 后台采集与 AI 授权") { tool = .quick }
            Button("全部历史字幕") { tool = .history }
            if model.canSaveMeeting {
                Button("会议摘要与待办") { tool = .digest }
                Button("导出会议") { tool = .exportMeeting }
                Button("保存本场") { tool = .saveMeeting }
            }
            if !active { Button("已保存的会议") { tool = .archive } }
            Button("智能回答与术语") { tool = .phrases }
            Button("IT 术语词库") { tool = .glossary }
            Button("AI 服务") { tool = .ai }
            Button("结束并清空本场", role: .destructive) { confirmClear = true }
                .disabled(!hasHistory && !active && !writer.hasWork && assistant.preparation.fields.isEmpty)
        } label: {
            Text("Aa").font(.headline).frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if showReplies && assistant.question != nil {
                        Image(systemName: "questionmark.bubble.fill").font(.caption2)
                    }
                }
        }.accessibilityLabel("显示与会议工具")
    }

    private func workspace(wide: Bool) -> some View {
        let typing = softKeyboard && tool == nil && !reading
        let side = wide && !typing
        let layout = side ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return VStack(spacing: 0) {
            header(wide || typing)
            Divider()
            if !typing { errors.lineLimit(2) }
            GeometryReader { geo in
                let split = MeetingLayoutPolicy.Split(
                    length: side ? geo.size.width : geo.size.height, side: side,
                    ratio: wide ? wideRatio : tallRatio, expanded: expanded,
                    keyboardEditorHeight: typing ? (writer.input.count > 300 ? 82 : 60) : nil)
                layout {
                    captionPane(typing: typing, side: side, historyPane: split.historyPane)
                        .frame(width: side ? split.pane : nil, height: side ? nil : split.pane).clipped()
                    separator(wide: side, length: split.free)
                        .frame(width: side ? split.bar : nil, height: side ? nil : split.bar)
                        .clipped().allowsHitTesting(split.bar > 0).accessibilityHidden(split.bar == 0)
                    ExpressionPanel(writer: writer, context: {
                        assistant.expressionContext(writer.input, transcript: model.transcript)
                    }, typing: typing, sideBySide: side, expanded: $expanded, reading: $reading,
                                    openSettings: { tool = .ai }, openPhrases: { tool = .phrases })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(surface)
                }.frame(width: geo.size.width, height: geo.size.height)
            }
        }.background(canvas)
    }

    private func separator(wide: Bool, length: CGFloat) -> some View {
        let ratio = wide ? $wideRatio : $tallRatio
        let limits = wide ? 0.32...0.68 : 0.30...0.62
        return ZStack {
            Rectangle().fill(Color.secondary.opacity(0.25))
                .frame(width: wide ? 1 : nil, height: wide ? nil : 1)
            Capsule().fill(Color.secondary).frame(width: wide ? 5 : 42, height: wide ? 42 : 5)
        }.contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { value in
            let delta = wide ? value.translation.width : value.translation.height
            if dragStart == nil { dragStart = ratio.wrappedValue }
            let proposed = (dragStart ?? ratio.wrappedValue) + Double(delta/length)
            ratio.wrappedValue = min(limits.upperBound, max(limits.lowerBound, proposed))
        }.onEnded { _ in dragStart = nil })
        .accessibilityLabel("字幕区占比").accessibilityValue("\(Int(ratio.wrappedValue * 100))%")
        .accessibilityAdjustableAction { direction in
            let proposed = ratio.wrappedValue + (direction == .increment ? 0.05 : -0.05)
            ratio.wrappedValue = min(limits.upperBound, max(limits.lowerBound, proposed))
        }
    }

    private func captionPane(typing: Bool, side: Bool, historyPane: CGFloat) -> some View {
        let currentOnly = typing || expanded
        let inset: CGFloat = 6
        return GeometryReader { geo in
            let historyHeight = (side ? geo.size.height : historyPane) * 0.54
            // Keep the list mounted at its normal size without letting its hidden
            // width enlarge the active caption's line wrapping in landscape.
            Color.clear
                .overlay(alignment: .topLeading) {
                    HistoryFeed(model: model, jpSize: historySize, zhSize: historySize,
                                language: captionLanguage, compact: true, follow: $follow, correction: $model.correction)
                        .frame(width: side ? max(0, historyPane - 2 * inset) : geo.size.width, height: historyHeight)
                        .opacity(currentOnly ? 0 : 1)
                        .allowsHitTesting(!currentOnly)
                        .accessibilityHidden(currentOnly)
                }
                .overlay(alignment: .bottom) {
                    ScrollView {
                        Group {
                            if typing { keyboardCaption }
                            else { captionContent(compact: true) }
                        }
                        .frame(width: geo.size.width, alignment: .leading)
                    }
                    .frame(width: geo.size.width,
                           height: currentOnly ? geo.size.height : max(0, geo.size.height - historyHeight))
                    .background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 15))
                }
        }.padding(.horizontal, inset)
    }
    private var emptyCaption: String {
        switch model.phase {
        case .idle: return hasHistory ? "本场暂无定稿" : "开始会议后显示字幕"
        case .running: return "等待日语语音…"
        case .paused: return "已暂停采集"
        default: return model.status
        }
    }
    private var keyboardCaption: some View {
        let final = model.transcript.segments.last
        let provisional = !model.transcript.provisional.isEmpty
        return VStack(alignment: .leading, spacing: 2) {
            Text(provisional ? model.transcript.provisional : final?.japanese ?? emptyCaption)
                .font(.subheadline.bold())
            if provisional && model.quickChinese, let preview = model.previewTranslation.chinese {
                Text("临时译文 · " + preview).foregroundStyle(.orange)
            } else if let final {
                Text((provisional ? "上句 · " : "") + chinese(final)).foregroundStyle(accent)
            }
        }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
    }
    private func captionContent(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            if !model.transcript.provisional.isEmpty {
                VStack(alignment: .leading, spacing: compact ? 4 : 7) {
                    Text("听写中 · 可能修正").font(.caption.bold()).foregroundStyle(.secondary)
                    if captionLanguage.showsJapanese {
                        SizedCaption(text: model.transcript.provisional, level: jpSize, weight: .semibold)
                    }
                    if captionLanguage.showsChinese {
                        if model.quickChinese, let text = model.previewTranslation.chinese {
                            Text("临时中文 · 可能遗漏否定").font(.caption2.bold()).foregroundStyle(.orange)
                            SizedCaption(text: text, level: zhSize).foregroundStyle(.orange)
                        } else if !captionLanguage.showsJapanese {
                            Text("等待中文翻译…").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .panel(compact ? 8 : 14)
            }
            if model.transcript.provisional.isEmpty, let latest = model.transcript.segments.last {
                VStack(alignment: .leading, spacing: compact ? 4 : 8) {
                    HStack {
                        Text(model.phase == .running ? "当前字幕" : "最新定稿字幕")
                            .font(.subheadline.bold()).foregroundStyle(accent)
                        Spacer()
                        Text(latest.correctionLabel).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .withCaptionPencil(latest, selection: $model.correction, enabled: model.canCorrect)
                    if captionLanguage.showsJapanese {
                        if let prefix = model.transcript.leadingContext {
                            Text("接上句 · " + prefix).font(.footnote).foregroundStyle(.secondary)
                        }
                        SizedCaption(text: latest.japanese, level: jpSize, weight: .semibold, selectable: false)
                    }
                    if captionLanguage.showsChinese {
                        if captionLanguage.showsJapanese && !compact { Divider() }
                        if !compact { Text("中文翻译").font(.caption.bold()).foregroundStyle(.secondary) }
                        if let prefix = model.transcript.leadingChinese {
                            Text("接上句 · " + prefix).font(.footnote).foregroundStyle(.secondary)
                        }
                        SizedCaption(text: chinese(latest), level: zhSize, weight: .medium, selectable: false)
                            .foregroundStyle(accent)
                        if case .failed(let error) = latest.translation {
                            Text(error).font(.caption).foregroundStyle(.orange)
                            Button { model.retry(latest) } label: { Text("重试翻译").font(.subheadline).frame(minHeight: 44) }
                        }
                    }
                }.padding(.horizontal, 10).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .leading)
                    .captionLongPress(latest, selection: $model.correction, enabled: model.canCorrect)
            } else if model.transcript.provisional.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(emptyCaption).font(.title3)
                    Text(model.phase == .running ? "识别中的日语会先显示。" : "旋转只切换界面，不会自动收音。")
                        .font(.caption).foregroundStyle(.secondary)
                }.panel(compact ? 8 : 14)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var replies: some View { replyContent(compact: false) }
    private var tonePicker: some View {
        HStack(spacing: 3) {
            ForEach(ReplyKind.allCases, id: \.self) { kind in
                Button { tone = kind } label: {
                    Text(kind == .confirm ? "待确认" : kind == .yes ? "肯定" : "婉拒")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tone == kind ? accent : Color.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 6)
                        .frame(minWidth: 44, maxWidth: .infinity)
                        .background(tone == kind ? accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(kind.rawValue)
                    .accessibilityAddTraits(tone == kind ? .isSelected : [])
            }
        }.padding(.horizontal, 4).background(canvas, in: RoundedRectangle(cornerRadius: 11))
    }
    private var pinButton: some View {
        Button { model.toggleReplyPin() } label: {
            Label(model.replyPin.snapshot == nil ? "锁定" : "解锁",
                  systemImage: model.replyPin.snapshot == nil ? "pin" : "pin.fill")
                .font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }.foregroundStyle(accent)
    }
    @ViewBuilder private var replyControls: some View {
        if model.visibleReply != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    Text("建议回答").font(.subheadline.bold()).fixedSize()
                    tonePicker.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    pinButton.fixedSize()
                }
                VStack(spacing: 4) {
                    HStack { Text("建议回答").font(.headline); Spacer(); pinButton }
                    tonePicker
                }
            }
        } else {
            Text("建议回答").font(.headline)
        }
    }
    private func replyContent(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 9) {
            replyControls
            if let reply = model.visibleReply {
                // Omit repeated questions only when the corresponding Japanese caption is actually visible.
                if !compact || !captionLanguage.showsJapanese || !model.transcript.provisional.isEmpty || reply.rowID != model.transcript.segments.last?.id {
                    Text(model.replyPin.snapshot == nil ? "对应问题" : "已锁定的原问题")
                        .font(.caption2).foregroundStyle(.secondary)
                    Text(reply.question).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let selected = reply.replies.first(where: { $0.kind == tone }) ?? reply.replies.first {
                    VStack(alignment: .leading, spacing: compact ? 4 : 7) {
                        SizedCaption(text: selected.japanese, level: replySize, weight: .semibold)
                        Text(selected.reading).font(.footnote).foregroundStyle(.secondary)
                        Text(selected.chinese).font(.subheadline)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !compact || tone != .confirm {
                        Text(tone == .confirm ? "事实不明时优先使用待确认回答。" : "仅在实际情况成立时照读。")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } else { Text("等待已定稿的提问或请求…").font(.subheadline).foregroundStyle(.secondary) }
        }.padding(.horizontal, compact ? 6 : 0).panel(compact ? 9 : 14)
    }
    @ViewBuilder private var terms: some View {
        let text = model.transcript.provisional.isEmpty ? (model.transcript.segments.last?.japanese ?? "") : model.transcript.provisional
        GlossaryHints(text: text, custom: customGlossary).equatable()
    }
    private var appearancePicker: some View {
        Picker("外观", selection: $appearance) {
            Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark")
        }
    }
    @ViewBuilder private var writingSettings: some View {
        Section("我想说") {
            NavigationLink("AI 服务与本地翻译") { ExpressionSettings(writer: writer) }
            NavigationLink("个人表达偏好") { PersonalExpressionSettings(assistant: assistant) }
            Toggle("AI 使用匹配的内置术语", isOn: $assistant.useBuiltIns)
        }
        AssistantOptions(assistant: assistant, writer: writer, meeting: model)
        ReadingSettings()
        Section("会议分区") {
            SizePicker(title: "历史字幕字号", value: $historySize)
            Toggle("显示历史时间", isOn: $showTime)
            Text("横屏字幕区 \(Int((wideRatio * 100).rounded()))%")
            Slider(value: $wideRatio, in: 0.32...0.68, step: 0.01).accessibilityLabel("横屏字幕占比")
            Text("竖屏字幕区 \(Int((tallRatio * 100).rounded()))%")
            Slider(value: $tallRatio, in: 0.30...0.62, step: 0.01).accessibilityLabel("竖屏字幕占比")
            Button("恢复默认比例") { wideRatio = 0.50; tallRatio = 0.55 }
        }
    }
    @AppStorage("v030.timestamps") private var showTime = true
    private var captureSettings: some View {
        Section {
            Toggle("本场允许后台和锁屏采集", isOn: Binding(
                get: { model.backgroundCapture }, set: { model.setBackgroundCapture($0) }
            )).disabled(model.phase != .running && model.phase != .paused)
        } header: {
            Text("连续会议")
        } footer: {
            Text("开始后可开启，仅本场有效。默认进入后台即暂停。开启后锁屏时将尝试继续采集原音源，可能增加耗电。进入后台会撤销本场 AI 授权，发生中断需手动继续。")
        }
    }
    private var settings: some View {
        NavigationStack {
            Form {
                if active { Section { HStack { Text(model.status); Spacer(); meetingControls } } }
                Section("字幕与显示") {
                    SizePicker(title: "日语字号", value: $jpSize)
                    SizePicker(title: "中文字号", value: $zhSize)
                    SizePicker(title: "回答字号", value: $replySize)
                    appearancePicker
                    Picker("字幕语言", selection: $captionLanguage) {
                        ForEach(CaptionLanguage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                captureSettings
                writingSettings
                Section("字幕速度") { speedControls }
                Section("回答助手") {
                    Toggle("显示回答建议", isOn: $showReplies)
                    LabeledContent("回答方式", value: useModel && model.modelStatus.isReady ? "设备端选句" : "固定话术")
                    if model.modelStatus.isReady { Toggle("智能选句", isOn: $useModel).disabled(model.busy) }
                    else { Text("Apple 智能暂不可用；固定话术仍可使用。").font(.caption).foregroundStyle(.secondary) }
                    Toggle("显示 IT 术语提示", isOn: $showTerms)
                    Button("IT 术语词库") { tool = .glossary }
                }
                Section("设备与工具") {
                    Button("语言资源管理") { tool = .resources }
                    Button("音源测试") { tool = .meter }.disabled(model.busy)
                    Button("模拟演示") { tool = .demo }.disabled(model.busy)
                    Button("性能诊断") { tool = .diagnostics }
                    Button("本场全部历史") { tool = .history }
                    Button("已保存的会议") { tool = .archive }.disabled(active)
                    Button("结束并清空本场字幕", role: .destructive) { confirmClear = true }.disabled(!hasHistory && !active && !writer.hasWork && assistant.preparation.fields.isEmpty)
                }
                Section("关于") {
                    LabeledContent("软件", value: appName); LabeledContent("版本", value: model.version)
                    Text("默认不保存字幕。结束后可手动加密保存到本机。会议摘要和待办仅在本机按次处理，已保存会议不会作为回答上下文。仅在确认发送问题或开启本场 AI 授权后才会外发所选内容。").font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("设置")
        }
    }
    private var quick: some View {
        NavigationStack {
            Form {
                captureSettings
                writingSettings
                Section("字幕速度") { speedControls }
                Section("辅助显示") {
                    Toggle("显示回答建议", isOn: $showReplies)
                    Toggle("显示 IT 术语提示", isOn: $showTerms)
                }
                Section("显示效果") {
                    Picker("字幕语言", selection: $captionLanguage) {
                        ForEach(CaptionLanguage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    SizePicker(title: "双语字号", value: Binding(get: { jpSize }, set: { jpSize = $0; zhSize = $0 }))
                    appearancePicker
                    SizedCaption(text: "おはようございます。", level: jpSize)
                    SizedCaption(text: "大家早上好。", level: zhSize)
                }
            }.navigationTitle("快捷设置").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { if active { meetingControls } }
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { tool = nil } }
                }
        }.presentationDetents([.large]).presentationDragIndicator(.visible)
    }
    @ViewBuilder private func toolView(_ item: Tool) -> some View {
        switch item {
        case .preparation: PreparationEditor(assistant: assistant, writer: writer, meeting: model)
        case .report: MeetingReportView(assistant: assistant, writer: writer, meeting: model)
        case .ai:
            NavigationStack {
                ExpressionSettings(writer: writer).toolbar {
                    ToolbarItem(placement: .primaryAction) { if active { meetingControls } }
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { tool = nil } }
                }
            }
        case .phrases:
            NavigationStack {
                ScrollView {
                    AnswerPanel(assistant: assistant, writer: writer, meeting: model)
                    if showReplies { replies }
                    if showTerms { terms }
                    Text("可在快捷设置中调整回答建议和 IT 术语提示。术语只在匹配当前字幕时显示。")
                        .font(.footnote).foregroundStyle(.secondary).padding()
                }
                .navigationTitle("智能回答与术语").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { tool = nil } }
                    ToolbarItem(placement: .confirmationAction) { if active { meetingControls } }
                }
            }
        case .quick: quick
        case .resources: Resources(model: model)
        case .history: HistorySheet(model: model, jpSize: jpSize, zhSize: zhSize, language: captionLanguage)
        case .saveMeeting: SaveMeetingView(model: model)
        case .digest, .exportMeeting:
            if let source = model.exportSource {
                if item == .digest { MeetingDigestView(source: source, writer: writer) }
                else { MeetingExportView(source: source) }
            }
        case .archive: MeetingArchiveView(writer: writer)
        case .glossary: GlossaryView(data: $customGlossary, meeting: model)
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
    let language: CaptionLanguage
    var compact = false
    @Binding var follow: HistoryFollowState
    @Binding var correction: CaptionDraft?
    @State private var position = ScrollPosition(idType: UUID.self)
    @State private var userMoving = false
    @AppStorage("v030.timestamps") private var showTime = true
    private var items: ArraySlice<Segment> {
        let rows = model.transcript.segments
        let currentIsSeparate = compact && model.transcript.provisional.isEmpty && !rows.isEmpty
        return rows.dropLast(currentIsSeparate ? 1 : 0)
    }
    private func markers(after id: UUID?) -> some View {
        ForEach(model.timeline.markers(after: id)) { mark in
            VStack(alignment: .leading, spacing: 3) {
                Label(clockText(mark.elapsed) + " · " + (mark.reason ?? "手动暂停"),
                      systemImage: mark.reason == nil ? "pause.circle" : "exclamationmark.circle")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                if !mark.unfinished.isEmpty && language.showsJapanese {
                    Text("未定稿 · " + mark.unfinished).font(.caption).foregroundStyle(.secondary)
                }
                if language.showsChinese, let preview = mark.previewChinese {
                    Text("临时译文 · 可能修正 · " + preview).font(.caption).foregroundStyle(.orange)
                }
            }.padding(.vertical, 5).padding(.horizontal, 7)
        }
    }
    private func bottomDistance(_ geometry: ScrollGeometry) -> Double {
        Double(max(0, geometry.contentSize.height - geometry.visibleRect.maxY))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            if !compact {
            HStack {
                Text("历史字幕").font(compact ? .subheadline.weight(.semibold) : .headline)
                Spacer()
                Text("\(model.transcript.segments.count) 条").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }.padding(.horizontal, 7).padding(.top, compact ? 5 : 8)
            Divider()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: compact ? 3 : 7) {
                    markers(after: nil)
                    ForEach(items) { row in
                        VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                            if row.userConfirmed || row.recognitionConflict != nil {
                                Text(row.correctionLabel).font(.caption2).foregroundStyle(.secondary)
                            }
                            if showTime { Text(clockText(Double(row.span.start)/1_000_000)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary) }
                            if language.showsJapanese {
                                SizedCaption(text: row.japanese, level: jpSize, weight: .medium, selectable: false)
                            }
                            if language.showsChinese {
                                SizedCaption(text: chinese(row), level: zhSize, selectable: false).foregroundStyle(.secondary)
                            if case .failed = row.translation {
                                Button { model.retry(row) } label: { Text("重试").font(.footnote).frame(minWidth: 44, minHeight: 44) }
                            }
                            }
                        }.padding(compact ? 7 : 10).frame(maxWidth: .infinity, alignment: .leading)
                            .captionLongPress(row, selection: $correction, enabled: model.canCorrect)
                            .withCaptionPencil(row, selection: $correction, enabled: model.canCorrect)
                            .background(row.id == model.transcript.segments.last?.id ? accent.opacity(0.09) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                            .id(row.id)
                        markers(after: row.id)
                        Divider()
                    }
                    if items.count < model.transcript.segments.count, let current = model.transcript.segments.last {
                        markers(after: current.id)
                    }
                    if items.isEmpty && model.timeline.pauseCount == 0 {
                        Text("本场的定稿字幕会依次显示在这里。").font(.caption).padding(7)
                    }
                }.scrollTargetLayout().padding(.horizontal, 4)
            }
            .scrollPosition($position, anchor: .top)
            .onScrollGeometryChange(for: Bool.self, of: { geometry in
                geometry.contentSize.height - geometry.visibleRect.maxY > 24
            }, action: { _, away in
                if userMoving && away { follow.userMoved(distanceFromBottom: 25) }
            })
            .onScrollPhaseChange { _, phase, context in
                if phase == .interacting || phase == .decelerating {
                    userMoving = true
                    follow.userMoved(distanceFromBottom: bottomDistance(context.geometry))
                } else if phase == .idle && userMoving {
                    follow.userMoved(distanceFromBottom: bottomDistance(context.geometry))
                    userMoving = false
                    if follow.following { position.scrollTo(edge: .bottom) }
                }
            }
            .onAppear { if follow.following { position.scrollTo(edge: .bottom) } }
            .onChange(of: model.timeline.pauseCount) { _, _ in
                if follow.following && !userMoving { position.scrollTo(edge: .bottom) }
            }
            .onChange(of: items.last) { _, _ in
                if follow.following && !userMoving { position.scrollTo(edge: .bottom) }
            }
            .onChange(of: model.meetingID) { _, _ in
                userMoving = false; follow.reset(); position.scrollTo(edge: .bottom)
            }
            if !compact || !follow.following {
            Divider()
            HStack {
                Text(follow.following ? "自动跟随" : "正在回看").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button { userMoving = false; follow.goToLatest(); position.scrollTo(edge: .bottom) } label: {
                    Label("回到最新", systemImage: "arrow.down.to.line")
                        .font(.footnote.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                }.foregroundStyle(accent)
            }.padding(.horizontal, 10)
            }
        }.background(compact ? canvas : surface, in: RoundedRectangle(cornerRadius: 15))
    }
}
private struct HistorySheet: View {
    @State private var showSave = false
    @State private var showExport = false
    @ObservedObject var model: MeetingModel
    let jpSize: Int
    let zhSize: Int
    let language: CaptionLanguage
    @State private var follow = HistoryFollowState()
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            HistoryFeed(model: model, jpSize: jpSize, zhSize: zhSize, language: language, follow: $follow, correction: $model.historyCorrection).padding(8)
                .sheet(item: $model.historyCorrection) { edit in CaptionEditor(model: model, edit: edit) }
                .navigationTitle("本场全部历史").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { MeetingControls(model: model) }
                    if model.canSaveMeeting {
                        ToolbarItemGroup(placement: .bottomBar) {
                            Button("保存本场") { showSave = true }
                            Spacer()
                            Button("导出会议") { showExport = true }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } }
                }
                .sheet(isPresented: $showSave) { SaveMeetingView(model: model) }
                .sheet(isPresented: $showExport) {
                    if let source = model.exportSource { MeetingExportView(source: source) }
                }
        }
    }
}
private struct Resources: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @State private var reverse = false
    @State private var preparing = false
    var body: some View {
        NavigationStack {
            Form {
                Section("语言资源") {
                    LabeledContent("日语识别", value: model.speechStatus.label)
                    LabeledContent("中文翻译", value: model.translationStatus.label)
                    if !model.speechStatus.isReady { Button("准备日语资源") { model.refreshResources(downloadSpeech: true) }.disabled(model.busy) }
                    if !model.translationStatus.isReady { Button("准备日中翻译") { preparing = true }.disabled(model.busy) }
                    Button("准备中译日（我想说）") { reverse = true }.disabled(model.busy)
                    Button("重新检查") { model.refreshResources() }.disabled(model.busy)
                }
                Section("回答与权限") {
                    LabeledContent("Apple Intelligence", value: model.modelStatus.label)
                    LabeledContent("麦克风", value: model.permissionStatus.rawValue)
                    Text("首次下载需要网络。生成模型不可用不影响基础字幕与固定话术。").font(.footnote)
                }
                if let error = model.translationResourceError { Text(error).foregroundStyle(.orange) }
            }.navigationTitle("语言资源").toolbar {
                ToolbarItem(placement: .cancellationAction) { MeetingControls(model: model) }
                ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } }
            }
            .sheet(isPresented: $reverse) { ReversePreparation() }
            .sheet(isPresented: $preparing, onDismiss: { model.cancelTranslationPreparation() }) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("日语 → 简体中文").font(.title2.bold())
                        Text("仅准备系统语言资源，不提交会议文本。首次下载需网络。")
                        Text(model.translationStatus.label)
                        if model.preparingTranslation { ProgressView() }
                        if let error = model.translationResourceError { Text(error).foregroundStyle(.orange) }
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
                Section("最近实际输入") {
                    Text(meter.audio.input)
                    if meter.phase == .idle { Text("已停止，显示本次最后一次采样。").font(.caption).foregroundStyle(.secondary) }
                    Text("\(Int(meter.audio.rate)) Hz · \(meter.audio.channels) 声道")
                    ProgressView(value: max(0,min(1,(meter.audio.level+80)/80)))
                    Text("\(meter.audio.level, specifier: "%.1f") dBFS · RMS")
                    Text("峰值 \(meter.audio.metrics.peakDB, specifier: "%.1f") dBFS")
                    if meter.audio.metrics.quietSeconds >= 3 {
                        Text("持续低电平，请检查音源和电脑音量。").foregroundStyle(.orange).font(.caption)
                    }
                    if meter.audio.metrics.peakDB >= -1 && meter.audio.metrics.sampledAt != nil {
                        Text("采样峰值接近上限，请降低输出音量。").foregroundStyle(.orange).font(.caption)
                    }
                    Text("只测音量，不识别、不保存音频。").font(.caption)
                }
                if let error = meter.errorMessage { Text(error).foregroundStyle(.orange) }
                if meter.permissionStatus == .denied {
                    Button("打开系统设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                }
            }.navigationTitle("音源测试")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { meter.stop(); dismiss() } } }
        }.onAppear { meter.switchMode(.meter); meter.selectInput(initial) }
            .onDisappear { meter.stop() }
            .onChange(of: scenePhase) { _, phase in if phase == .background { meter.background() } else if phase == .active { meter.foreground() } }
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
    @ViewBuilder private func latencyRows(_ title: String, window: LatencyWindow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text("平均 \(ms(window.mean)) · P50 \(ms(window.percentile(0.50))) · P95 \(ms(window.percentile(0.95)))")
                .font(.caption).foregroundStyle(.secondary)
            Text("最近 \(window.samples.count) / 累计 \(window.totalCount) 次").font(.caption2).foregroundStyle(.secondary)
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section("资源与权限") {
                    LabeledContent("版本与构建号", value: model.diagnosticVersion)
                    LabeledContent("识别", value: model.speechStatus.label)
                    LabeledContent("翻译", value: model.translationStatus.label)
                    LabeledContent("生成", value: model.modelStatus.label)
                    LabeledContent("麦克风", value: model.permissionStatus.rawValue)
                    Button("重新检查") { model.refreshResources() }.disabled(model.busy)
                }
                Section("会议状态") {
                    LabeledContent("状态", value: model.status)
                    LabeledContent("暂停 / 成功续会", value: "\(model.timeline.pauseCount) / \(model.timeline.resumeCount)")
                    LabeledContent("本场后台采集", value: model.backgroundCapture ? "允许" : "关闭")
                    Text("会议计时只累计采集时间。中断原因见全部历史字幕。").font(.caption)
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
                Section("音频与识别流") {
                    let metrics = model.audio.metrics
                    let events = model.transcript.events
                    LabeledContent("最近实际输入", value: model.audio.input)
                    LabeledContent("已处理输入", value: String(format: "%.1f s", metrics.inputSeconds))
                    LabeledContent("已送入识别器", value: String(format: "%.1f s", metrics.submittedSeconds))
                    LabeledContent("输入缓冲块", value: "\(metrics.buffers)")
                    LabeledContent("RMS / 采样峰值", value: String(format: "%.0f / %.0f dBFS", metrics.rmsDB, metrics.peakDB))
                    LabeledContent("接近满幅的采样次数", value: "\(metrics.nearClipSamples)")
                    LabeledContent("最近连续低电平", value: String(format: "%.1f s", metrics.quietSeconds))
                    LabeledContent("临时结果回调", value: "\(events.volatileCallbacks)")
                    LabeledContent("原始定稿回调", value: "\(model.rawFinalCount)")
                    LabeledContent("组句后 / 接纳", value: "\(events.finalCallbacks) / \(events.acceptedFinals)")
                    LabeledContent("历史行数", value: "\(model.transcript.segments.count)")
                    LabeledContent("结果最晚音频位置", value: String(format: "%.1f s", events.latestAudioEnd))
                    LabeledContent("末次结果到达时间", value: events.latestCallbackAt.map { String(format: "%.1f s", $0) } ?? "未收到")
                    LabeledContent("待翻译 / 执行中", value: "\(model.pendingCount) / \(model.inFlightCount)")
                    if model.pendingCount >= 8 { Text("正式译文正在排队；原日语已保留。").foregroundStyle(.orange).font(.caption) }
                    if metrics.quietSeconds >= 3 { Text("检测到持续低电平；检查接线、音量或是否存在真实静音。").foregroundStyle(.orange).font(.caption) }
                    if metrics.nearClipSamples > 0 { Text("曾采样到接近满幅的峰值；可能过载，适当降低输出音量。").foregroundStyle(.orange).font(.caption) }
                    Text("音频数据为最近一次约 100 ms 间隔的采样汇总；峰值可能漏掉瞬时尖峰。识别回调只统计有效时间范围，定稿接纳包含修订；差值不等同于丢句，静音也会产生时间差。").font(.caption)
                }
                Section("定稿处理明细") {
                    let totals = model.transcript.events
                    LabeledContent("新增 / 原文修订", value: "\(totals.insertions) / \(totals.revisions)")
                    LabeledContent("同文重放", value: "\(totals.replays)")
                    LabeledContent("多行覆盖次数 / 被替换行数", value: "\(totals.replacements) / \(totals.removedRows)")
                    LabeledContent("空文本 / 重叠不明", value: "\(totals.emptyFinals) / \(totals.ambiguousFinals)")
                    Text("接纳包括新增、原文修订和多行覆盖。历史行数等于新增行数加覆盖次数，再减去被替换行数。重试翻译不增加定稿数。").font(.caption)
                }
                Section("近 256 次延迟统计") {
                    latencyRows("日语定稿", window: model.transcript.timing.finalLatency)
                    latencyRows("临时更新间隔", window: model.transcript.timing.previewIntervals)
                    latencyRows("中文翻译", window: model.translationLatency)
                    latencyRows("翻译排队", window: model.translationWait)
                    Text("P50 为中位附近，P95 为高延迟分位；仅统计已测量样本，非实际屏幕渲染耗时。").font(.caption)
                }
                Section("可恢复错误") {
                    Text(model.errorMessage ?? "音源／识别：无")
                    Text(model.translationResourceError ?? "翻译资源：无")
                    Text(model.translationError ?? "字幕翻译：无")
                    Text(model.generationError ?? "生成：无")
                }
                Section("隐私") { Text("不保存音频、上下文或诊断日志。字幕仅在结束后手动确认保存时写入本机。仅在明确开始后采集。默认进入后台暂停。本场可手动允许后台采集，系统资源可能需联网下载。") }
            }.navigationTitle("诊断").toolbar {
                ToolbarItem(placement: .cancellationAction) { MeetingControls(model: model) }
                ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}
