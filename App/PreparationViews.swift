import SwiftUI
import Translation
import UIKit

private struct PreparationRows: View {
    let items: [PreparationLine]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            ForEach(items, id: \.label) { item in
                GridRow(alignment: .firstTextBaseline) {
                    Text(item.label).foregroundStyle(.secondary).fixedSize()
                    if item.label == "会议类型" {
                        Text(item.value).fontWeight(.semibold).foregroundStyle(accent)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        Text(item.value).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PreparationCard: View {
    @ObservedObject var assistant: MeetingAssistant
    let edit: () -> Void
    let openReport: () -> Void
    @State private var expanded = true
    private var draft: MeetingPreparation { assistant.preparation }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if draft.fields.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("会前准备").font(.headline)
                        Text("选填，不影响开始会议").font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Button { expanded.toggle() } label: {
                        HStack {
                            Text("会前准备").font(.headline)
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                        }.frame(minHeight: 44)
                    }.foregroundStyle(.primary)
                }
                Spacer()
                Button(action: edit) {
                    Label(draft.fields.isEmpty ? "填写" : "编辑", systemImage: "square.and.pencil")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }
            }
            if !draft.fields.isEmpty {
                Divider()
                if expanded {
                    PreparationRows(items: draft.fields)
                    if assistant.permission.background {
                        Label("本场已允许 AI 使用会前信息", systemImage: "checkmark.shield").font(.caption).foregroundStyle(accent)
                    }
                    Button(action: openReport) {
                        Label(assistant.report == nil ? "生成日语汇报" : "查看日语汇报", systemImage: "sparkles")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 46)
                            .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
                    }.disabled(draft.topics.isEmpty)
                    if draft.topics.isEmpty { Text("填写背景或任一进度项即可生成。").font(.footnote) }
                } else {
                    Text(draft.fields.prefix(2).map(\.value).joined(separator: " · "))
                        .font(.subheadline).lineLimit(2)
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 12)
            .background(surface, in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.secondary.opacity(0.16)))
    }
}

struct PreparationEditor: View {
    @ObservedObject var assistant: MeetingAssistant
    @ObservedObject var writer: ExpressionModel
    @ObservedObject var meeting: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MeetingPreparation
    @State private var background: Bool
    @State private var clear = false
    init(assistant: MeetingAssistant, writer: ExpressionModel, meeting: MeetingModel) {
        self.meeting = meeting
        self.assistant = assistant
        self.writer = writer
        _draft = State(initialValue: assistant.preparation)
        _background = State(initialValue: assistant.permission.background)
    }
    private func field(_ label: String, _ text: Binding<String>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label).foregroundStyle(.secondary).fixedSize()
            TextField("选填", text: text, axis: .vertical).lineLimit(1...5)
                .accessibilityLabel(label)
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("会议类型", $draft.kind)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(["每日朝会", "进度同步", "技术讨论", "问题排查"], id: \.self) { kind in
                                Button(kind) { draft.kind = kind }.buttonStyle(.bordered)
                            }
                        }
                    }
                    field("会议背景", $draft.background)
                } header: { Text("会议信息 · 全部选填") }
                Section("我的进度") {
                    field("昨日完成", $draft.yesterday)
                    field("今日计划", $draft.today)
                    field("当前问题", $draft.issues)
                    field("预计完成", $draft.estimate)
                    Button("预计完成设为未定") { draft.estimate = "未定" }
                }
                Section {
                    Toggle("AI 表达与回答时使用会议背景", isOn: $background)
                        .disabled(!writer.config.enabled || draft.fields.isEmpty)
                    if !draft.valid { Text("会议类型最多 40 字，其他每项最多 300 字。").foregroundStyle(.orange) }
                } header: { Text("本场会议") } footer: {
                    if !writer.config.enabled {
                        Text("当前仅在本地使用。可在设置中启用 AI 服务。")
                    } else {
                        Text("开启后，生成和改写会向 \(writer.config.endpoint) 附上以上全部会前信息。实时字幕需另行授权。关闭仍可单独生成汇报。")
                    }
                }
                Section {
                    Button("清空会前准备", role: .destructive) { clear = true }
                } footer: { Text("仅存于内存。暂停时保留，结束本场会议会清除会前信息和汇报。") }
            }
            .navigationTitle("编辑会前准备").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                if meeting.phase != .idle {
                    ToolbarItem(placement: .primaryAction) {
                        MeetingControls(model: meeting)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        writer.cancel()
                        assistant.save(draft, useBackground: writer.config.enabled && background)
                        dismiss()
                    }.disabled(!draft.valid)
                }
            }
            .confirmationDialog("清空会前信息？点完成后生效。", isPresented: $clear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { draft = MeetingPreparation(); background = false }
            }
        }
        .onChange(of: assistant.live) { _, live in if !live { dismiss() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            // This editor can stay open under the settings navigation stack.
            background = false
            clear = false
        }
        .interactiveDismissDisabled(draft != assistant.preparation || background != assistant.permission.background)
    }
}

struct RequestSummary: View {
    let request: ExpressionRequest
    let endpoint: String
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("接收方").font(.caption).foregroundStyle(.secondary)
            Text(endpoint).font(.subheadline.bold()).textSelection(.enabled)
            Text("表达方式 · " + request.style.rawValue).font(.footnote)
            if !request.context.terms.isEmpty {
                Text("匹配术语").font(.headline)
                Text(request.context.terms.joined(separator: "\n"))
            }
            if !request.context.preferences.isEmpty { Text("表达偏好 · " + request.context.preferences) }
            if !request.context.captions.isEmpty {
                Text("问题之前的定稿字幕").font(.headline)
                Text(request.context.captions.joined(separator: "\n"))
            }
            if let previous = request.previous { Text("改写原稿\n" + previous) }
        }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MeetingReportView: View {
    @ObservedObject var assistant: MeetingAssistant
    @ObservedObject var writer: ExpressionModel
    @ObservedObject var meeting: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var previewRewrite = false
    @State private var reading = false
    @State private var settings = false
    private var preview: Bool { assistant.report == nil || previewRewrite }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if preview { confirmation }
                    else if let report = assistant.report { result(report) }
                    if let message = assistant.reportMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }
            .navigationTitle(preview ? (writer.config.enabled ? "确认发送内容" : "本地生成汇报") : "日语汇报")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("编辑") { editing = true }.disabled(assistant.reporting)
                }
                if meeting.phase != .idle {
                    ToolbarItem(placement: .primaryAction) {
                        MeetingControls(model: meeting)
                    }
                }
            }
            .sheet(isPresented: $editing) { PreparationEditor(assistant: assistant, writer: writer, meeting: meeting) }
            .sheet(isPresented: $settings) {
                NavigationStack { Form { ReadingSettings() }.toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { settings = false } }
                } }
            }
            .fullScreenCover(isPresented: $reading) {
                if let report = assistant.report {
                    ExpressionReader(meeting: meeting, version: ExpressionVersion(text: report.text, local: report.local, seconds: 0),
                                     parallel: report.topics.map(\.source), reportLines: report.lines)
                }
            }
            .onChange(of: assistant.reporting) { _, working in if !working { previewRewrite = false } }
            .onChange(of: assistant.live) { _, live in if !live { dismiss() } }
        }.onDisappear { assistant.cancelReport() }
    }

    @ViewBuilder private var confirmation: some View {
        if writer.config.enabled {
            RequestSummary(request: assistant.reportRequest(style: writer.style, rephrase: previewRewrite),
                           endpoint: writer.config.endpoint)
            Divider()
            Text("本次发送 · 仅用于日语汇报").font(.headline)
        } else { Text("使用本机中译日资源逐项翻译，无需联网。").font(.subheadline) }
        PreparationRows(items: assistant.preparation.fields)
        Label("不含音频或字幕，不改变本场背景授权。", systemImage: "checkmark.shield")
            .foregroundStyle(accent).font(.footnote)
        if assistant.reporting {
            ProgressView("正在生成汇报…")
            Button("取消生成") { assistant.cancelReport() }
        } else {
            Button {
                assistant.generateReport(writer: writer, rephrase: previewRewrite)
            } label: {
                Text(writer.config.enabled ? "确认并生成" : "本地生成").frame(maxWidth: .infinity, minHeight: 40)
            }.buttonStyle(.borderedProminent).tint(brand).disabled(assistant.preparation.topics.isEmpty)
            Button("取消") { if previewRewrite { previewRewrite = false } else { dismiss() } }
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func result(_ report: ReportDraft) -> some View {
        Text([assistant.preparation.kind, report.local ? "本地翻译" : "AI 汇报", "中日对照"]
            .filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline.bold()).foregroundStyle(accent)
        ForEach(report.lines.indices, id: \.self) { i in
            VStack(alignment: .leading, spacing: 5) {
                JapaneseReading(text: report.lines[i])
                Text(report.topics[i].source).foregroundStyle(.secondary)
            }
        }
        Divider()
        HStack {
            if writer.config.enabled { Button("换个说法") { previewRewrite = true } }
            Spacer()
            Button("复制日语") { UIPasteboard.general.string = report.text }
            Spacer()
            Button("假名") { settings = true }
        }.frame(minHeight: 44)
        Button { reading = true } label: {
            Label("全屏照读", systemImage: "viewfinder").frame(maxWidth: .infinity, minHeight: 40)
        }.buttonStyle(.borderedProminent).tint(brand)
    }
}

struct ResourceSummary: View {
    @ObservedObject var meeting: MeetingModel
    @ObservedObject var writer: ExpressionModel
    let resources: () -> Void
    let ai: () -> Void
    @State private var expanded = false
    @State private var reverse: Bool?
    @Environment(\.scenePhase) private var phase
    private var missing: Int {
        [meeting.speechStatus.isReady, meeting.translationStatus.isReady, reverse == true].filter { !$0 }.count
    }
    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(spacing: 12) {
                LabeledContent("日语识别", value: meeting.speechStatus.label)
                LabeledContent("日语 → 中文翻译", value: meeting.translationStatus.label)
                LabeledContent("中文 → 日语翻译", value: reverse == true ? "已安装" : "待准备")
                if reverse == false {
                    Text("不影响直接开会。缺少中译日资源时无法离线生成汇报或回退。").foregroundStyle(.secondary)
                }
                Button("管理语言资源与权限", action: resources)
                Divider()
                Button(action: ai) {
                    HStack {
                        Text("AI 日语生成")
                        Spacer()
                        Text(writer.config.enabled ? "已配置" : "可选 · 未启用")
                        Image(systemName: "chevron.right")
                    }
                }
            }.font(.subheadline).padding(.top, 12)
        } label: {
            HStack {
                Text("资源检查").font(.headline)
                Spacer()
                if meeting.checkingResources || reverse == nil { Text("检查中…").font(.footnote) }
                else if missing == 0 { Label("语言就绪", systemImage: "checkmark.circle.fill").foregroundStyle(accent) }
                else { Text("\(missing) 项待处理").font(.subheadline).foregroundStyle(.orange) }
            }.frame(minHeight: 44)
        }.padding(.horizontal, 16).padding(.vertical, 6).background(surface, in: RoundedRectangle(cornerRadius: 18))
        .task(id: phase) {
            if phase == .active {
                reverse = await LanguageAvailability().status(from: AppleTranslation.target, to: AppleTranslation.source) == .installed
                if missing > 0 { expanded = true }
            }
        }
    }
}
