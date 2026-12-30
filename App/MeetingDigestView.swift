import SwiftUI

/// One presentation, one meeting. No archive writes, relay requests or background retries.
struct MeetingDigestView: View {
    let lines: [SavedMeeting.Line]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var request: Bool?
    @State private var progress = ""
    @State private var output: DigestEngine.Output?
    @State private var failureMessage: String?
    @State private var showTasks = false
    @State private var reviewed: Set<Int> = []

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
            }
        }
        .opacity(phase == .active ? 1 : 0)
        .onChange(of: phase) { _, value in
            if value != .active { reset() }
        }
        .task(id: request) {
            guard let useAI = request, phase == .active else { return }
            do {
                let result = try await DigestEngine.run(lines: lines, useAI: useAI) { index, total in
                    if !Task.isCancelled { progress = "正在整理第 \(index) / \(total) 组" }
                }
                try Task.checkCancellation()
                if phase == .active && request == useAI { output = result }
            } catch {
                guard !Task.isCancelled else { return }
                reset()
                failureMessage = "本次整理已中断，可重试或选择本机摘录。"
            }
        }
    }

    private func reset() {
        request = nil
        output = nil
        progress = ""
        failureMessage = nil
        reviewed.removeAll()
        showTasks = false
    }

    private var options: some View {
        List {
            Section {
                Label("本场共 \(lines.count) 条定稿", systemImage: "text.bubble")
                    .font(.headline)
                Text("确认有权处理后再选择。按整场整理，包括搜索未显示的字幕。仅在这台 iPhone 上处理，不上传、不保存整理结果。关闭或离开应用后清除。")
                Text("只向本机模型提供日语定稿和编号。不会读取会前资料、草稿或其他会议。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                if let reason = DigestEngine.unavailableReason {
                    Label(reason, systemImage: "info.circle").foregroundStyle(.secondary)
                } else {
                    Button { request = true } label: {
                        Label("用本机 AI 生成摘要和待办", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.borderedProminent).tint(brand)
                }
                Button { request = false } label: {
                    Label("使用本机规则摘录", systemImage: "text.quote")
                        .frame(minHeight: 44)
                }
                if let failureMessage { Text(failureMessage).foregroundStyle(.orange) }
            } footer: {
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
                if output.requestedAI {
                    Text("本机 AI 要点 \(generated) 条 · 规则摘录 \(output.items.count - generated) 条")
                    if output.fallbackBatches > 0 {
                        Text("\(output.fallbackBatches) 组因文本过长或模型不可用，已改用规则摘录。")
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
                LabeledContent("负责人", value: item.owner ?? "待确认")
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
}
