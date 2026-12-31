import SwiftUI

struct MeterTool: View {
    let initial: InputKind
    let selection: WiredSelection?
    let apply: (WiredSelection) -> Bool
    @StateObject private var meter = MeetingModel()
    @State private var loaded = false
    @State private var handoffFailed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                sourceControls
                if let error = meter.errorMessage {
                    Text(error).foregroundStyle(.orange)
                }
                if meter.permissionStatus == .denied {
                    Button("打开系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                if meter.phase != .idle || meter.audio.identity != nil { levels }
                AudioDiagnosticSections(model: meter, selectable: true)
            }
            .navigationTitle("音源测试与诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { meter.stop(); dismiss() }
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            meter.switchMode(.meter)
            meter.selectInput(initial)
            if let selection, initial == .external { meter.chooseWired(selection) }
        }
        .onDisappear { meter.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { meter.background() }
            if phase == .active { meter.foreground() }
        }
    }

    @ViewBuilder private var sourceControls: some View {
        Section {
            Picker("音源", selection: Binding(get: { meter.kind }, set: { meter.selectInput($0) })) {
                ForEach(InputKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }.disabled(meter.busy)
            if meter.kind == .external {
                Picker("兼容性对照", selection: Binding(get: { meter.inputProfile }, set: { meter.selectProfile($0) })) {
                    ForEach(InputProfile.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.disabled(meter.busy)
            }
            if meter.phase == .idle {
                Button(meter.diagnostics.category == "—" ? "检测输入设备" : "重新检测设备") {
                    handoffFailed = false
                    meter.probeInputs()
                }.disabled(meter.busy)
            }
        } footer: {
            Text("检测会短暂激活音频会话，不采集。更改配置或重新检测后，请重新选择设备。")
        }
        Section {
            if meter.kind == .external {
                if let device = meter.selectedDevice {
                    Label(device.label, systemImage: "checkmark.circle")
                } else {
                    Text("检测后在下方「可用输入」中点选设备。").foregroundStyle(.secondary)
                }
            }
            Toggle("已确认有权处理当前音源", isOn: $meter.authorized)
                .disabled(meter.busy || !meter.inputConfirmed)
            if meter.phase == .idle {
                Button("开始音源测试") { meter.start() }
                    .disabled(!meter.authorized || !meter.inputConfirmed || meter.busy)
            } else {
                if meter.phase == .preparing {
                    HStack { ProgressView(); Text(meter.diagnostics.stage) }
                }
                Button(meter.phase == .running ? "停止测试" : "取消", role: .destructive) { meter.stop() }
            }
        } footer: {
            Text("只测电平，不识别、不保存音频。外接输入不会自动切回手机麦克风。")
        }
    }

    @ViewBuilder private var levels: some View {
        Section(meter.phase == .running ? "实际输入与电平" : "最近一次采样") {
            if meter.audio.identity != nil {
                Text(meter.audio.input)
                Text("\(Int(meter.audio.rate)) Hz · \(meter.audio.channels) 声道")
            }
            if meter.audio.metrics.sampledAt != nil {
                ProgressView(value: max(0, min(1, (meter.audio.level + 80) / 80)))
                if let wired = meter.audio.metrics.wired {
                    WiredMeterReadings(metrics: meter.audio.metrics, wired: wired)
                    if meter.phase == .running {
                        WiredGainControls(model: meter)
                    }
                } else {
                    Text("RMS \(meter.audio.level, specifier: "%.1f") dBFS · 峰值 \(meter.audio.metrics.peakDB, specifier: "%.1f") dBFS")
                }
                if meter.audio.metrics.quietSeconds >= 3 {
                    Text("持续低电平，请检查接线和电脑音量。").foregroundStyle(.orange)
                }
                if meter.audio.metrics.wired == nil && meter.audio.metrics.peakDB >= -1 {
                    Text("峰值接近上限，请降低输出音量。").foregroundStyle(.orange)
                }
                if let choice = meter.wiredSelection, meter.audio.identity == choice.device.identity,
                   meter.audio.metrics.wired?.gain == choice.gain,
                   meter.diagnostics.matched, meter.diagnostics.failure == nil, meter.errorMessage == nil {
                    Button("使用此设备作为会议音源") {
                        meter.stop()
                        if apply(choice) { dismiss() } else { handoffFailed = true }
                    }
                    Text("将停止测试并带回设备、配置和增益。开会时仍须授权。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if handoffFailed { Text("会议当前无法更换音源。").foregroundStyle(.orange) }
                }
            } else { Text("尚无采样数据").foregroundStyle(.secondary) }
        }
    }
}

struct WiredMeterReadings: View {
    let metrics: AudioMetrics
    let wired: WiredLevels

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("RMS / 峰值 · dBFS").font(.caption).foregroundStyle(.secondary)
            LabeledContent("原始输入", value: pair(metrics.rmsDB, metrics.peakDB))
            LabeledContent("处理后", value: pair(wired.processedRMS, wired.processedPeak))
            LabeledContent("近 10 秒原始峰值", value: String(format: "%.1f dBFS", wired.recentPeak))
        }.monospacedDigit()
        if wired.fullScaleRisk {
            Label("检测到连续满幅，可能已削波。请降低设备增益或电脑音量，软件衰减无法修复失真。", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).font(.footnote)
        } else if wired.recentPeak >= -1 {
            Text("原始峰值接近上限，请降低设备增益或电脑音量。").foregroundStyle(.orange).font(.footnote)
        } else {
            Text("近 10 秒未检测到连续满幅").font(.footnote).foregroundStyle(.secondary)
        }
    }
    private func pair(_ rms: Double, _ peak: Double) -> String {
        String(format: "%.1f / %.1f", rms, peak)
    }
}

private struct WiredGainControls: View {
    @ObservedObject var model: MeetingModel
    @State private var draft: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.diagnostics.gainAdjustable, let actual = model.diagnostics.deviceGain, (0...1).contains(actual) {
                let percent = draft ?? Double(actual) * 100
                LabeledContent("设备输入增益", value: "\(Int(percent.rounded()))%")
                Slider(value: Binding(get: { percent }, set: { draft = $0 }), in: 0...100, step: 1,
                       onEditingChanged: { editing in
                    guard !editing, let value = draft else { return }
                    draft = nil
                    model.adjustWiredGain(InputGain(device: Float(value / 100), reductionDB: model.inputGain.reductionDB))
                }).accessibilityLabel("设备输入增益")
                Text("松手后显示系统回读值。保持电脑音量不变，重放同一段声音比较原始峰值。")
                    .font(.footnote).foregroundStyle(.secondary)
                if let previous = model.peakBeforeGainChange {
                    LabeledContent("上次调节前原始峰值", value: String(format: "%.1f dBFS", previous))
                        .font(.footnote)
                }
            } else {
                LabeledContent("设备输入增益", value: "当前输入不可调")
                Text("若原始输入过载，请降低电脑音量或单独衰减采集线的信号。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("软件衰减", value: "\(-model.inputGain.reductionDB) dB")
            Slider(value: Binding(get: { Double(model.inputGain.reductionDB) }, set: { value in
                model.adjustWiredGain(InputGain(device: model.inputGain.device, reductionDB: Int(value.rounded())))
            }), in: 0...40, step: 1).accessibilityLabel("软件衰减")
            Text("向右调低送入识别的音量，不改变耳机音量。先保持 0 dB，检查原始峰值。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct AudioDiagnosticSections: View {
    @ObservedObject var model: MeetingModel
    let selectable: Bool
    private var info: AudioDiagnostics { model.diagnostics }
    private var inventory: AudioInventory { info.inventory }

    var body: some View {
        if info.category != "—" {
            Section {
                if inventory.ports == nil {
                    Text("系统未返回 availableInputs（nil）")
                } else if inventory.all.isEmpty {
                    Text("输入列表为空")
                } else {
                    let devices = inventory.all
                    ForEach(devices.indices, id: \.self) { index in
                        deviceRow(devices[index], number: index + 1)
                    }
                }
                if let reason = inventory.issue(for: info.kind),
                   reason != .multiple || (selectable && model.selectedDevice == nil) {
                    Text(reason.message).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("可用输入 · availableInputs")
            } footer: {
                Text("序号只对应这次列表。UID 只显示有效性，不保存设备标识。")
            }
            routes
            session
        }
    }

    @ViewBuilder private func deviceRow(_ device: AudioPortInfo, number: Int) -> some View {
        let rejection = inventory.rejection(device, for: info.kind)
        let expected = selectable ? model.selectedDevice?.identity : info.requested
        let selected = device.identity != nil && device.identity == expected
        VStack(alignment: .leading, spacing: 6) {
            Text("\(number). \(device.name)").font(.headline)
            Text("\(device.rawType) · UID \(device.validUID ? "有效" : "无效")")
                .font(.subheadline).foregroundStyle(.secondary)
            if let rejection {
                Text(device.type == .builtIn && info.kind == .external
                     ? "内置麦克风不能用于外接模式" : rejection.message)
                    .font(.footnote).foregroundStyle(.secondary)
            } else if model.kind == .external && selectable {
                Button {
                    model.chooseWired(WiredSelection(device: device, profile: model.inputProfile))
                } label: {
                    Label(selected ? "已选择" : "选择此输入", systemImage: selected ? "checkmark.circle.fill" : "circle")
                        .frame(minHeight: 44)
                }.buttonStyle(.borderless).disabled(model.busy || selected)
            } else if selected || (info.kind == .microphone && device.identity == info.requested) {
                Text("所选设备").font(.footnote)
            }
        }.padding(.vertical, 3)
    }

    private var routes: some View {
        Section("输入路由") {
            LabeledContent("首选 preferredInput", value: info.preferred?.label ?? "未指定")
            if info.actual.isEmpty { Text("currentRoute.inputs 为空") }
            let actual = info.actual
            ForEach(actual.indices, id: \.self) { index in
                let port = actual[index]
                LabeledContent("实际输入 \(index + 1)", value: port.label + (port.validUID ? " · UID 有效" : " · UID 无效"))
            }
            LabeledContent("本次请求与实际类型、UID", value: info.requested == nil ? "未请求" : (info.matched ? "一致" : "不一致"))
            LabeledContent("路由等待", value: duration(info.routeMS))
            if let gain = info.deviceGain {
                LabeledContent("设备增益 · 系统回读", value: String(format: "%.0f%%", gain * 100))
                LabeledContent("允许调节设备增益", value: info.gainAdjustable ? "是" : "否")
            }
            if let failure = info.failure, failure != model.errorMessage {
                Text(failure).foregroundStyle(.orange)
            }
        }
    }

    private func duration(_ value: Int?) -> String { value.map { "\($0) ms" } ?? "—" }
    private var session: some View {
        Section {
            LabeledContent("阶段", value: info.stage)
            LabeledContent("会话类别", value: info.category)
            LabeledContent("会话模式", value: info.mode)
            LabeledContent("会话输入", value: String(format: "%.0f Hz · %d 声道", info.rate, info.channels))
            LabeledContent("激活时可见输入", value: info.initialCount.map { String($0) } ?? "nil")
            LabeledContent("枚举等待", value: duration(info.enumerationMS))
            LabeledContent("输入与路由变化通知", value: String(info.changes))
        } header: {
            Text(info.active ? "音频会话 · 已激活" : "音频会话 · 最近一次快照")
        } footer: {
            Text("仅本机内存显示。会话结束后保留停用前的列表和路由，重试时重新核验。")
        }
    }
}
