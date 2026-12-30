import SwiftUI

/// One presentation, one meeting. A remote run needs its own confirmation, even for saved meetings.
struct MeetingDigestView: View {
    let source: MeetingExport
    private var lines: [SavedMeeting.Line] { source.lines }
    @ObservedObject var writer: ExpressionModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var request: DigestEngine.Mode?
    @State private var pending: DigestService?
    @State private var progress = ""
    @State private var output: DigestEngine.Output?
    @State private var failureMessage: String?
    @State private var showTasks = false
    @State private var reviewed: Set<Int> = []
    @State private var ownerEdits: [Int: String] = [:]
    @State private var editingOwner: Int?
    @State private var showExport = false

    var body: some View {
        NavigationStack {
            Group {
                if let output { results(output) }
                else if request != nil {
                    VStack(spacing: 16) {
                        ProgressView()
                        Text(progress).foregroundStyle(.secondary)
                        Button("取消整理") { reset() }
                    }
                } else { options }
            }
            .navigationTitle("会议摘要与待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { reset(); dismiss() }
                }
                if output != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("导出") { editingOwner = nil; showExport = true }
                            .disabled(editingOwner != nil)
                    }
                }
            }
        }
        .opacity(phase == .active ? 1 : 0)
        .onChange(of: phase) { _, value in
            if value != .active { reset() }
        }
        .onChange(of: writer.serviceRevision) { _, _ in reset() }
        .onChange(of: writer.speed) { _, _ in reset() }
        .onDisappear { if !showExport { reset() } }
        .sheet(isPresented: $showExport) {
            if let output {
                MeetingExportView(source: MeetingExport(
                    lines: lines, startedAt: source.startedAt, title: source.title,
                    items: output.items, owners: ownerEdits, reviewed: reviewed))
            }
        }
        .alert(item: $pending) { service in confirmation(service) }
        .task(id: request) {
            guard let mode = request, phase == .active else { return }
            do {
                let result = try await DigestEngine.run(lines: lines, mode: mode) { index, total in
                    if !Task.isCancelled { progress = "正在整理第 \(index) / \(total) 组" }
                }
                try Task.checkCancellation()
                if phase == .active && request == mode { output = result }
            } catch {
                guard !Task.isCancelled else { return }
                reset()
                failureMessage = "本次整理已中断，可重试或选择本机摘录。"
            }
        }
    }

    private func reset() {
        showExport = false
        pending = nil
        request = nil
        output = nil
        progress = ""
        failureMessage = nil
        reviewed.removeAll()
        editingOwner = nil
        ownerEdits.removeAll()
        showTasks = false
    }

    private func confirmation(_ service: DigestService) -> Alert {
        let count = MeetingDigest.batches(MeetingDigest.sources(lines)).count
        let detail = """
        \(service.address.base.absoluteString)
        \(service.model) · \(service.speed.rawValue) · \(service.config.api.rawValue)

        将分 \(count) 组处理本场全部 \(lines.count) 条日语定稿和编号，包括搜索隐藏的内容。不发送音频、译文、标题或会前资料。超长单句仅本机摘录。

        服务方可能留存内容并收费。取消只能停止后续发送。请确认有权外发本场内容。
        """
        return Alert(title: Text("允许本次发送整场定稿？"), message: Text(verbatim: detail),
                     primaryButton: .default(Text("确认并发送")) {
                         guard phase == .active, writer.config == service.config, writer.speed == service.speed else { return }
                         request = .relay(service)
                     }, secondaryButton: .cancel(Text("取消")))
    }

    private var options: some View {
        List {
            Section {
                Label("本场共 \(lines.count) 条定稿", systemImage: "text.bubble")
                    .font(.headline)
                Text("按整场整理，包括搜索未显示的字幕。关闭或离开应用后清除本机整理结果。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                if let service = DigestService(writer.config, speed: writer.speed) {
                    Button { pending = service } label: {
                        Label("用已配置的 AI 服务整理", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.borderedProminent).tint(brand)
                    Text(verbatim: "\(service.model) · \(service.speed.rawValue) · \(service.address.base.absoluteString)")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("确认后才外发日语定稿。服务失败时停止外发，剩余内容改用本机规则。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("如需外部 AI，请先在「设置 → AI 服务与本地翻译」配置并启用服务。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: { Text("外部服务 · 逐次确认") }
            Section {
                Button { request = .rules } label: {
                    Label("使用本机规则摘录", systemImage: "text.quote")
                        .frame(minHeight: 44)
                }
                if let reason = DigestEngine.unavailableReason {
                    Label(reason, systemImage: "info.circle").foregroundStyle(.secondary)
                } else {
                    Button { request = .apple } label: {
                        Label("用本机 AI 生成摘要和待办", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.borderedProminent).tint(brand)
                }
                if let failureMessage { Text(failureMessage).foregroundStyle(.orange) }
            } header: { Text("仅在本机处理") } footer: {
                Text("规则摘录按日语关键词归类，显示已有译文或日语原句，可能漏掉隐含表达。")
            }
        }
        .disabled(phase != .active || lines.isEmpty)
    }

    private func results(_ output: DigestEngine.Output) -> some View {
        let tasks = output.items.filter { $0.kind == .task }
        let summaries = output.items.count - tasks.count
        let generated = output.items.filter(\.generated).count
        return List {
            Section {
                Picker("整理结果", selection: $showTasks) {
                    Text("摘要 \(summaries)").tag(false)
                    Text("待办 \(tasks.count)").tag(true)
                }.pickerStyle(.segmented)
                if output.mode != .rules {
                    Text("\(output.mode.label) 要点 \(generated) 条 · 规则摘录 \(output.items.count - generated) 条")
                    if let reason = output.relayFailure {
                        Text(reason + "已停止外发。").font(.footnote).foregroundStyle(.orange)
                    }
                    if output.fallbackBatches > 0 {
                        Text("\(output.fallbackBatches) 组已改用本机规则摘录。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else { Text("本机规则摘录 · 未使用 AI") }
                Text("结果可能有误，请展开来源核对。核对标记仅本次有效，不代表任务已完成。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if showTasks {
                if tasks.isEmpty {
                    Text("未提取到明确待办，请对照原文确认。").foregroundStyle(.secondary)
                } else {
                    Section("已核对 \(reviewed.count) / \(tasks.count)") {
                        ForEach(tasks) { item in row(item) }
                    }
                }
            } else if summaries == 0 {
                Text(tasks.isEmpty ? "没有提取到明确要点，请回看原文。" : "本次仅提取到待办，请切换到「待办」。")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(MeetingDigest.Kind.allCases.filter { $0 != .task }, id: \.rawValue) { kind in
                    let points = output.items.filter { $0.kind == kind }
                    if !points.isEmpty {
                        Section(kind.rawValue) {
                            ForEach(points) { item in row(item) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ item: MeetingDigest.Item) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: item.text).font(.body)
            if item.kind == .task {
                ownerField(item)
                LabeledContent("期限", value: item.deadline ?? "待确认")
            }
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: lines[item.source.line].japanese)
                    if let translation = lines[item.source.line].chinese {
                        Text(verbatim: translation).foregroundStyle(accent)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            } label: {
                let time = clockText(Double(item.source.startUS) / 1_000_000)
                Text("\(item.generated ? "AI" : "摘录") · 来源 #\(item.source.line + 1) · \(time)")
                    .font(.caption.monospacedDigit())
            }
            if item.kind == .task {
                Toggle("已核对原文", isOn: Binding(
                    get: { reviewed.contains(item.id) },
                    set: { checked in
                        if checked { reviewed.insert(item.id) } else { reviewed.remove(item.id) }
                    }
                )).font(.subheadline).tint(brand)
            }
        }.padding(.vertical, 5)
    }

    @ViewBuilder private func ownerField(_ item: MeetingDigest.Item) -> some View {
        let value = ownerEdits[item.id] ?? item.owner ?? ""
        if editingOwner == item.id {
            HStack {
                TextField("负责人（仅本次）", text: Binding(
                    get: { ownerEdits[item.id] ?? item.owner ?? "" },
                    set: { newValue in
                        ownerEdits[item.id] = String(newValue.prefix(40))
                        reviewed.remove(item.id)
                    }
                ))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { editingOwner = nil }
                Button("完成") { editingOwner = nil }.buttonStyle(.borderless)
            }
            Text("仅更正本次待办，不发送或改写原始字幕。")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Button { editingOwner = item.id } label: {
                HStack {
                    Text(ownerEdits[item.id] == nil ? "负责人" : "负责人（手动）")
                    Spacer()
                    Text(verbatim: value.trimmingCharacters(in: .whitespaces).isEmpty ? "待确认" : value)
                    Image(systemName: "pencil")
                }.frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityHint("仅更正本次整理的负责人")
        }
    }
}
