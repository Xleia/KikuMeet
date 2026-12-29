import SwiftUI

struct AssistantOptions: View {
    @ObservedObject var assistant: MeetingAssistant
    @ObservedObject var writer: ExpressionModel
    @ObservedObject var meeting: MeetingModel
    @State private var confirmAutomatic = false
    @State private var confirmContext = false
    @State private var edit = false
    private var site: String { writer.config.endpoint }
    var body: some View {
        Section {
            Button("编辑会前准备与背景授权") { edit = true }
            Picker("定稿上下文", selection: $assistant.count) {
                ForEach(GenerationContext.counts, id: \.self) { Text("最近 \($0) 条").tag($0) }
            }
            Toggle("本场附带定稿字幕", isOn: Binding(get: { assistant.permission.captions }, set: { on in
                if on { confirmContext = true } else { writer.cancel(); assistant.setCaptions(false) }
            })).disabled(!assistant.live || !writer.config.enabled)
            Toggle("本场自动生成推荐回答", isOn: Binding(get: { assistant.permission.automatic }, set: { on in
                if on { confirmAutomatic = true } else { assistant.setAutomatic(false, writer: writer) }
            })).disabled(!assistant.live || !writer.config.enabled)
        } header: { Text("本场 AI 授权") } footer: {
            Text("开始会议后可开启。修改条数会关闭字幕授权，需重新确认。自动模式会向已配置服务发送新识别的问题或请求。结束或进入后台时撤销授权。不会自动发言。")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            confirmContext = false
            confirmAutomatic = false
        }
        .sheet(isPresented: $edit) { PreparationEditor(assistant: assistant, writer: writer, meeting: meeting) }
        .alert("允许本场附带定稿字幕？", isPresented: $confirmContext) {
            Button("仅本场允许") { assistant.setCaptions(true) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("生成、改写和回答时向 \(site) 发送最近 \(assistant.count) 条日语定稿。回答仅使用所选问题之前的定稿。请确认有权外发。")
        }
        .alert("开启本场自动回答？", isPresented: $confirmAutomatic) {
            Button("仅本场开启") { assistant.setAutomatic(true, writer: writer) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("新定稿提问将自动发送给 \(site)，并附上已授权的背景、上下文、匹配术语与偏好。可能产生费用。锁定问题时暂停。")
        }
    }
}

struct PersonalExpressionSettings: View {
    @ObservedObject var assistant: MeetingAssistant
    @State private var draft: String
    @Environment(\.dismiss) private var dismiss
    init(assistant: MeetingAssistant) {
        self.assistant = assistant
        _draft = State(initialValue: assistant.preference)
    }
    var body: some View {
        Form {
            Section {
                TextField("例如，优先使用短句和常用 N2 词汇", text: $draft, axis: .vertical)
                    .lineLimit(4...10).accessibilityLabel("自定义表达指令")
                Text("\(draft.count) / 300").font(.caption).foregroundStyle(.secondary)
                Button("清空指令") { draft = "" }
            } header: { Text("个人表达偏好") } footer: {
                Text("只填写通用的语气、措辞和句长偏好。保存后会留在本机，生成表达、汇报和回答时随请求发送。请勿填写客户信息或凭证。")
            }
        }
        .navigationTitle("表达偏好").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    assistant.preference = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                }.disabled(draft.count > 300)
            }
        }
    }
}

struct AnswerPanel: View {
    @ObservedObject var assistant: MeetingAssistant
    @ObservedObject var writer: ExpressionModel
    @ObservedObject var meeting: MeetingModel
    @State private var preview: AnswerPreview?
    @State private var history = false
    private var target: MeetingQuestion? { assistant.question }
    private func generate() {
        if writer.config.enabled {
            preview = assistant.previewAnswer(writer: writer, transcript: meeting.transcript)
        } else {
            assistant.generateAnswer(writer: writer, transcript: meeting.transcript)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("智能回答", systemImage: "bubble.left.and.text.bubble.right").font(.headline)
                Spacer()
                Button("选择历史") { history = true }.frame(minHeight: 44)
                    .disabled(meeting.transcript.segments.isEmpty)
            }
            if let question = target {
                HStack(alignment: .top) {
                    Text(question.text).font(.body.weight(.medium)).textSelection(.enabled)
                    Spacer()
                    Button { assistant.togglePin() } label: {
                        Label(assistant.pinned ? "解锁" : "锁定", systemImage: assistant.pinned ? "pin.fill" : "pin")
                            .fixedSize().frame(minHeight: 44)
                    }
                }
                Picker("回答立场", selection: Binding(get: { assistant.stance }, set: { value in
                    pinIfNeeded(); assistant.stance = value
                })) {
                    ForEach(AnswerStance.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                TextField("补充事实或关键词（选填）", text: Binding(get: { assistant.supplement }, set: { value in
                    pinIfNeeded(); assistant.supplement = value
                }), axis: .vertical)
                    .lineLimit(1...4).textFieldStyle(.roundedBorder)
                if assistant.supplement.count > 300 { Text("请将补充控制在 300 字内。").foregroundStyle(.orange) }
                if assistant.answering {
                    HStack { ProgressView("回答生成中…"); Spacer(); Button("取消") { assistant.cancelAnswer() } }
                } else {
                    Button(action: generate) {
                        Label(assistant.answer == nil ? "生成回答" : "重新生成", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }.buttonStyle(.borderedProminent).tint(brand).disabled(assistant.supplement.count > 300)
                }
                if let message = assistant.answerMessage { Text(message).font(.footnote).foregroundStyle(.secondary) }
                if let answer = assistant.answer {
                    JapaneseReading(text: answer)
                    Button("复制回答") { UIPasteboard.general.string = answer }
                }
                Text("预览发送内容时会锁定当前问题。解锁后继续跟随，问题被修订时旧回答作废。事实不明时请选择待确认。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("等待定稿中的提问或请求，也可以从历史选择任一句。").font(.subheadline).foregroundStyle(.secondary)
            }
            if assistant.permission.automatic {
                Button("关闭本场自动回答") { assistant.setAutomatic(false, writer: writer) }
            }
        }.padding(16).background(surface, in: RoundedRectangle(cornerRadius: 16))
        .onChange(of: target) { _, _ in preview = nil }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            preview = nil
        }
        .sheet(isPresented: $history) {
            NavigationStack {
                List {
                    ForEach(meeting.transcript.segments.reversed()) { row in
                        Button(row.japanese) { assistant.select(row); history = false }
                    }
                }
                .navigationTitle("选择本场定稿").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { history = false } } }
            }
        }
        .sheet(item: $preview) { shown in
            NavigationStack {
                ScrollView {
                    let request = shown.request
                    VStack(alignment: .leading, spacing: 14) {
                        RequestSummary(request: request, endpoint: shown.endpoint)
                        Text("本次发送的问题").font(.headline)
                        Text(shown.question.text)
                        if case .answer(let stance, _) = request.purpose {
                            Text("立场 · " + stance.rawValue)
                        }
                        if !request.input.isEmpty { Text("补充 · " + request.input) }
                        if !request.context.preparation.isEmpty { Text(request.context.preparation) }
                        Button("确认仅本次生成") {
                            assistant.generateAnswer(writer: writer, transcript: meeting.transcript, confirming: shown)
                            preview = nil
                        }.buttonStyle(.borderedProminent)
                    }.padding()
                }.navigationTitle("确认发送内容").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { preview = nil } } }
            }
        }
    }
    private func pinIfNeeded() {
        if target != nil && !assistant.pinned { assistant.togglePin() }
    }
}
