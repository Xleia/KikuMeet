import SwiftUI

/// Both orientations use the same controls and the same test session.
struct WiredInputPicker: View {
    @ObservedObject var model: MeetingModel
    @Binding var advanced: Bool
    let confirm: () -> Void
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var authorizeTest = false

    private var devices: [AudioPortInfo] {
        // A selection passed in from the lobby has no probe snapshot in this meter yet.
        if model.diagnostics.category == "—", let chosen = model.selectedDevice { return [chosen] }
        return model.diagnostics.inventory.candidates(for: .external)
    }

    var body: some View {
        GeometryReader { geo in
            let wide = MeetingLayoutPolicy.usesLandscape(width: Double(geo.size.width), height: Double(geo.size.height))
            let columns = wide && !typeSize.isAccessibilitySize
            let pinActions = !typeSize.isAccessibilitySize && geo.size.height > 290
            VStack(spacing: 0) {
                heading.padding(.top, wide ? 6 : 14)
                ScrollView {
                    VStack(spacing: 14) {
                        notices
                        if columns {
                            HStack(spacing: 20) {
                                deviceList
                                gainPanel
                            }
                        } else {
                            deviceList
                            gainPanel
                        }
                        if !pinActions { actions(columns: false) }
                    }
                    .padding(.vertical, wide ? 6 : 14)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.center, for: .alignment)
                if pinActions { actions(columns: columns).padding(.vertical, wide ? 8 : 14) }
            }
            .padding(.horizontal, wide ? 20 : 16)
        }
        .background(canvas.ignoresSafeArea())
        .tint(accent)
        .alert("开始音源测试？", isPresented: $authorizeTest) {
            Button("取消", role: .cancel) {}
            Button("确认并开始") {
                guard model.inputConfirmed, !model.busy else { return }
                model.authorized = true
                model.start()
            }
        } message: {
            Text("请确认你有权处理当前音源。测试只测电平，不识别、不保存音频。")
        }
    }

    private var heading: some View {
        Text("选择外接设备")
            .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 48)
            .frame(maxWidth: .infinity, minHeight: 48)
            .overlay(alignment: .trailing) {
                Button(action: close) {
                    Image(systemName: "xmark").font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40).background(surface, in: Circle())
                        .frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("关闭")
            }
    }

    @ViewBuilder private var notices: some View {
        if let reason = model.errorMessage ?? model.diagnostics.failure {
            Label(reason, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
        }
        if model.permissionStatus == .denied {
            Button("打开系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }.frame(minHeight: 44)
        }
    }

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("可用设备").foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    model.probeInputs()
                } label: {
                    Label(model.diagnostics.category == "—" && model.selectedDevice == nil ? "检测输入设备" : "重新检测",
                          systemImage: "arrow.clockwise").frame(minHeight: 44)
                }.disabled(model.busy)
            }.font(.subheadline.weight(.semibold))
            if devices.isEmpty {
                Group {
                    if model.phase == .preparing {
                        ProgressView("正在检测输入设备…")
                    } else {
                        Text(model.diagnostics.category == "—" ? "接入有线设备后，点「检测输入设备」。" : "未发现可用设备，请检查接线后重新检测。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(12).frame(maxWidth: .infinity, minHeight: 76)
                .background(surface, in: RoundedRectangle(cornerRadius: 18))
            } else {
                ForEach(devices, id: \.uid) { device in
                    deviceRow(device)
                }
            }
            Label("断线即暂停，不自动切换到手机麦克风。", systemImage: "info.circle")
                .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 4)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func deviceRow(_ device: AudioPortInfo) -> some View {
        let selected = device.identity == model.selectedDevice?.identity
        return Button {
            model.selectWiredDevice(device)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "cable.connector").font(.title2).foregroundStyle(accent)
                    .frame(width: 48, height: 48).background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.name).font(.headline)
                    Text("外接有线音频").font(.subheadline).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(selected ? accent : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 82)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(selected ? accent : Color.clear, lineWidth: 1.5) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(model.busy || selected)
    }

    private var gainPanel: some View {
        WiredGainPanel(model: model) {
            if model.busy { model.stop() }
            else { authorizeTest = true }
        }
    }

    private func actions(columns: Bool) -> some View {
        let layout = columns ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 16))
        return layout {
            Button { advanced = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(accent).font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("高级设置").font(.headline)
                        Text("软件衰减、兼容性与诊断").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading).padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(surface, in: RoundedRectangle(cornerRadius: 18))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(action: confirm) {
                Text("使用此设备").font(.headline).frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            .controlSize(.large).tint(brand)
            .disabled(model.verifiedWiredSelection == nil)
            .accessibilityHint("测试通过后可用。停止测试并返回首页，开会时需另行授权。")
        }
    }
}

private struct WiredGainPanel: View {
    @ObservedObject var model: MeetingModel
    let test: () -> Void
    @State private var draft: Double?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var running: Bool { model.phase == .running }
    private var actual: Float? {
        guard let source = model.audio.identity, source == model.selectedDevice?.identity,
              model.diagnostics.requested == source, model.diagnostics.matched,
              let value = model.diagnostics.deviceGain, (0...1).contains(value) else { return nil }
        return value
    }
    private var adjustable: Bool { running && actual != nil && model.diagnostics.gainAdjustable }
    private var percent: Double? { draft ?? (actual ?? model.inputGain.device).map { Double($0) * 100 } }
    private var memoryLabel: String {
        if !model.rememberWiredGain { return "仅本次使用，确认后清除已存设置" }
        if model.savedWiredGain == model.inputGain { return "已载入上次设置" }
        if model.savedWiredGain != nil && model.inputGain == InputGain() { return "确认后恢复默认设置" }
        return "确认后记住增益与软件衰减"
    }

    var body: some View {
        VStack(spacing: 4) {
            gain
            Divider()
            testControls
            if running, let levels = model.audio.metrics.wired {
                if levels.fullScaleRisk {
                    Label("可能已削波，请降低设备增益或电脑音量。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                } else if levels.recentPeak >= -1 {
                    Label("输入接近上限，请降低设备增益或电脑音量。", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                } else if model.audio.metrics.quietSeconds >= 3 {
                    Text("持续低电平，请检查接线和电脑音量。").font(.footnote).foregroundStyle(.orange)
                }
            }
            Divider()
            Toggle(isOn: $model.rememberWiredGain) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("记住此设备的设置").font(.body.weight(.medium))
                    Text(memoryLabel).font(.footnote).foregroundStyle(.secondary)
                }
            }.frame(minHeight: 52).disabled(model.selectedDevice == nil)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .onChange(of: model.phase) { _, _ in draft = nil }
    }

    private var gain: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("输入增益").font(.headline)
                if let percent {
                    Text("\(Int(percent.rounded()))%").font(.title3.bold()).monospacedDigit().foregroundStyle(accent)
                }
                Spacer(minLength: 4)
                Button {
                    draft = nil
                    model.resetWiredGain()
                } label: {
                    Label("恢复默认", systemImage: "arrow.counterclockwise")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                .disabled(model.inputGain == InputGain() || (model.busy && !running))
                .accessibilityHint("恢复设备初始增益，软件衰减归零")
            }
            if actual != nil && !model.diagnostics.gainAdjustable {
                Text("当前输入不可调，过载时请降低电脑音量。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let displayed = percent {
                Slider(value: Binding(get: { percent ?? displayed }, set: { draft = $0 }), in: 0...100, step: 1,
                       onEditingChanged: { editing in
                    guard !editing, let value = draft else { return }
                    draft = nil
                    model.adjustWiredGain(InputGain(device: Float(value / 100), reductionDB: model.inputGain.reductionDB))
                })
                .frame(minHeight: 44).disabled(!adjustable)
                .accessibilityLabel("设备输入增益")
            } else if running {
                Text("当前输入未返回有效的增益读数。").font(.footnote).foregroundStyle(.secondary)
            }
            if !running && actual == nil {
                Text(model.selectedDevice == nil ? "请先选择设备" : "开始音源测试后可调节增益")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var testControls: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
        let sampled = running && model.audio.metrics.sampledAt != nil
        let fraction = sampled ? max(0, min(1, (model.audio.level + 80) / 80)) : 0
        return layout {
            Text("实时电平").font(.subheadline.weight(.medium))
            HStack(spacing: 3) {
                ForEach(0..<18, id: \.self) { bar in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Double(bar) < fraction * 18 ? Color.mint : Color.secondary.opacity(0.22))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 14, maxHeight: 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("输入电平")
            .accessibilityValue(sampled ? String(format: "%.1f dBFS", model.audio.level) : "暂无采样")
            Button(running ? "停止测试" : (model.busy ? "取消" : "开始音源测试"), action: test)
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                .disabled(!model.busy && model.selectedDevice == nil)
        }
    }
}
