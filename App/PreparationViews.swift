import SwiftUI
import AVFoundation
import Combine

struct MeetingLobby: View {
    @ObservedObject var model: MeetingModel
    @Binding var tool: MeetingTool?
    let wide: Bool
    let grants: Bool
    let start: () -> Void
    let back: () -> Void
    @State private var inventory = AudioInventory(ports: nil)
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 26

    private func refresh() {
        inventory = AudioInventory(ports: AVAudioSession.sharedInstance().availableInputs?.map { AudioPortInfo($0) })
    }
    private var needsDevice: Bool { model.kind == .external && model.selectedDevice == nil }
    private var source: String {
        if model.kind == .microphone { return "手机麦克风 · 练习" }
        if let device = model.selectedDevice { return device.name }
        let count = inventory.candidates(for: .external).count
        return count == 0 ? "选择外接设备" : "发现 \(count) 个有线输入，待确认"
    }
    private var header: some View {
        HStack(spacing: 12) {
            MeetingLogo()
            Spacer(minLength: 0)
            Button { tool = .archive } label: {
                ViewThatFits(in: .horizontal) {
                    Label("会议记录", systemImage: "archivebox")
                    Image(systemName: "archivebox")
                }.frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("会议记录")
            Button { tool = .settings } label: {
                Image(systemName: "gearshape").frame(width: 44, height: 44)
            }.accessibilityLabel("设置")
        }
        .font(.body.weight(.medium))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 6)
        .disabled(model.phase != .idle)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("实时会议助手")
                .font(.system(size: titleSize, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text("实时识别日语、翻译中文，并提供日语回答建议。")
                .font(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        VStack(spacing: 14) {
            if let message = model.errorMessage {
                Text(message).font(.footnote).foregroundStyle(.orange)
            } else if needsDevice {
                Label {
                    Text("请先选择外接设备").foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                }.font(.subheadline.weight(.medium))
            }
            if model.phase == .preparing {
                Button("取消启动") { model.cancelOpening() }
                    .buttonStyle(.bordered).controlSize(.large)
            } else {
                Button(action: start) {
                    Label("开始会议", systemImage: "play.fill")
                        .font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .controlSize(.large).tint(brand).disabled(!model.canStart)
                .accessibilityHint("点击开始即确认有权收音，启动时将复核音源。")
            }
            Label("仅使用已获授权的音源，会议默认不保存。", systemImage: "checkmark.shield")
                .font(.footnote).foregroundStyle(.secondary)
            if model.meetingStartedAt != nil {
                Button("返回上一场", action: back).frame(minHeight: 44).disabled(model.busy)
            }
        }.frame(maxWidth: .infinity)
    }

    private func line(_ name: String, _ icon: String, _ value: String, _ item: MeetingTool,
                      ready: Bool = false, highlighted: Bool = false) -> some View {
        Button { tool = item } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(accent).frame(width: 24).accessibilityHidden(true)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(name).font(.callout.weight(.semibold)).layoutPriority(1)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    if ready {
                        Label("已就绪", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                    } else {
                        Text(value)
                            .font(.subheadline.weight(highlighted ? .semibold : .regular))
                            .foregroundStyle(highlighted ? accent : Color.secondary)
                            .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.bold())
                    .foregroundStyle(highlighted ? accent : Color.secondary)
                    .accessibilityHidden(true)
            }.padding(.vertical, 10).frame(minHeight: wide ? 44 : 58).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }

    private var audioInput: some View {
        VStack(alignment: .leading, spacing: wide ? 8 : 12) {
            sectionTitle("音频输入")
            InputPicker(model: model, microphoneTitle: "手机麦克风")
                .controlSize(.large)
                .padding(.bottom, wide ? 2 : 4)
            VStack(spacing: 0) {
                line("音源", "cable.connector", source, .meter, highlighted: needsDevice)
                if needsDevice {
                    ForEach(inventory.candidates(for: .external), id: \.uid) { port in
                        Divider()
                        Button {
                            model.chooseWired(.init(device: port, profile: .measurement))
                        } label: {
                            Label("选用 \(port.label)", systemImage: "checkmark.circle")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }.disabled(model.busy)
                    }
                }
            }.padding(.horizontal, 12).background(surface, in: RoundedRectangle(cornerRadius: 18))
            Label(model.kind == .external ? "断线即暂停，不自动切换到手机麦克风。" : "麦克风可能收录周围谈话，请确认练习环境。",
                  systemImage: "info.circle")
                .font(.footnote).foregroundStyle(.secondary)
            if model.permissionStatus == .denied {
                Button("打开系统设置，检查麦克风权限") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: wide ? 22 : 34) {
            audioInput
            VStack(alignment: .leading, spacing: wide ? 8 : 12) {
                sectionTitle("会议功能")
                VStack(spacing: 0) {
                    line("日语识别", "waveform", model.speechStatus.label, .resources, ready: model.speechStatus.isReady)
                    Divider()
                    line("本地翻译", "globe", model.translationStatus.label, .resources, ready: model.translationStatus.isReady)
                    Divider()
                    line("AI 增强", "sparkles", grants ? "本场已授权" : "未开启", .grants)
                }.padding(.horizontal, 12).background(surface, in: RoundedRectangle(cornerRadius: 18))
            }
        }.disabled(model.phase != .idle)
    }

    var body: some View {
        let columns = wide && !typeSize.isAccessibilitySize
        let pinActions = !wide && !typeSize.isAccessibilitySize
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                if columns {
                    HStack(spacing: 32) {
                        VStack(spacing: 36) { introduction; actions }
                        devices
                    }.padding(.horizontal, 22).padding(.vertical, 14)
                } else {
                    VStack(spacing: 42) {
                        introduction
                        devices
                        if !pinActions { actions }
                    }.padding(.horizontal, 18).padding(.vertical, 28)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if pinActions {
                    actions.padding(.horizontal, 18).padding(.vertical, 12).background(canvas)
                }
            }
            .background(canvas)
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)) { _ in refresh() }
    }
}

private struct InputPicker: View {
    @ObservedObject var model: MeetingModel
    var microphoneTitle = "手机麦克风 · 练习"
    var body: some View {
        Picker("音频输入", selection: Binding(get: { model.kind }, set: { model.selectInput($0) })) {
            Text("外接音频").tag(InputKind.external)
            Text(microphoneTitle).tag(InputKind.microphone)
        }.pickerStyle(.segmented).disabled(model.busy)
    }
}

struct SessionGrants: View {
    @ObservedObject var model: MeetingModel
    @ObservedObject private var writer: ExpressionModel
    @State private var speech: Bool
    @State private var captions: Bool
    let apply: (Bool, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    init(model: MeetingModel, speech: Bool, captions: Bool, apply: @escaping (Bool,Bool) -> Void) {
        self.model = model
        writer = model.writer
        _speech = State(initialValue: speech)
        _captions = State(initialValue: captions)
        self.apply = apply
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("接收方") {
                    NavigationLink("AI 服务") { ExpressionSettings(writer: writer) }
                        .disabled(model.phase != .idle)
                    if writer.config.enabled, let address = try? RelayAddress(writer.config.endpoint) {
                        Text(address.base.absoluteString).font(.footnote)
                        Text(writer.config.model(writer.speed)).font(.footnote)
                    } else { Text("未启用服务。可先在设置中配置，或继续使用设备端翻译。") }
                }
                Section {
                    Toggle("发言与回答", isOn: $speech)
                    Text("只在点生成或重新生成后发送。普通发言仅用输入和改写内容。回答还会发送引用及最多五条相关前文。").font(.footnote)
                    Toggle("定稿字幕翻译", isOn: $captions)
                    Text("开启后自动发送新定稿及最多两条相关前文。").font(.footnote)
                } header: { Text("仅授权本场") } footer: {
                    Text("仅传必要文字及允许发送的匹配术语，不传音频。可能产生服务费用。请先确认会议允许外发。后台、结束或更换服务后授权失效。")
                }.disabled(!writer.config.enabled)
            }
            .navigationTitle("本场 AI 增强").navigationBarTitleDisplayMode(.inline)
            .onChange(of: writer.serviceRevision) { _, _ in speech = false; captions = false }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") { apply(writer.config.enabled && speech, writer.config.enabled && captions); dismiss() }
                }
            }
        }
    }
}

struct ConferenceSettings: View {
    @ObservedObject var model: MeetingModel
    @Environment(\.dismiss) private var dismiss
    @State private var subtool: MeetingTool?
    @AppStorage("v022.customGlossary") private var glossary = Data()
    @AppStorage("v050.captionSize") private var size = 1
    var body: some View {
        NavigationStack {
            Form {
                Section("会议") {
                    NavigationLink {
                        Form {
                            InputPicker(model: model)
                            Button("音源测试与设备选择") { subtool = .meter }.disabled(model.busy)
                            Text("输入变化时不会自动切换到其他音源。")
                        }.navigationTitle("音频输入")
                    } label: { Label("音频输入", systemImage: "cable.connector") }
                    NavigationLink {
                        Form {
                            Picker("字幕字号", selection: $size) {
                                Text("较小").tag(0)
                                Text("标准").tag(1)
                                Text("较大").tag(2)
                                Text("特大").tag(3)
                            }.pickerStyle(.segmented)
                            CaptionText(japanese: "申請システムのリリース日は決まりましたか？",
                                        chinese: "申请系统的上线日期定了吗？", latest: true, pending: false)
                        }.navigationTitle("字幕显示")
                    } label: { Label("字幕显示", systemImage: "textformat.size") }
                    NavigationLink {
                        Form {
                            ReadingSettings()
                            JapaneseReading(text: "日程を確認して、午後にご連絡します。")
                        }.navigationTitle("发言辅助")
                    } label: { Label("发言辅助", systemImage: "text.bubble") }
                }
                Section {
                    NavigationLink { ExpressionSettings(writer: model.writer) } label: {
                        Label("AI 服务", systemImage: "sparkles")
                    }.disabled(model.phase != .idle)
                    Button { subtool = .glossary } label: { Label("个人术语", systemImage: "book") }
                    NavigationLink {
                        Form {
                            Button("语言资源管理") { subtool = .resources }
                            Button("音源测试与设备选择") { subtool = .meter }.disabled(model.busy)
                            Button("性能诊断") { subtool = .diagnostics }
                        }.navigationTitle("设备诊断")
                    } label: { Label("设备诊断", systemImage: "waveform.path.ecg") }
                } header: { Text("语言与设备") } footer: {
                    Text("KikuMeet · \(model.diagnosticVersion)\n会中点顶部 AI 或本地按钮管理本场授权。")
                }
            }
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { MeetingControls(model: model) }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .sheet(item: $subtool) { item in
                switch item {
                case .meter:
                    MeterTool(initial: model.kind, selection: model.wiredSelection) { model.chooseWired($0) }
                case .resources: Resources(model: model)
                case .glossary: GlossaryView(data: $glossary, meeting: model)
                default: DiagnosticsView(model: model)
                }
            }
        }
    }
}
