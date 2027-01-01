import SwiftUI
import AVFoundation
import Combine
import UIKit

enum MeetingTool: String, Identifiable {
    case settings, meter, glossary, resources, diagnostics, save, archive, grants
    var id: String { rawValue }
}

struct MeetingView: View {
    @ObservedObject var model: MeetingModel
    @ObservedObject private var live: LiveConversation
    @ObservedObject private var writer: ExpressionModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var tool: MeetingTool?
    @State private var setup = false
    @State private var loaded = false
    @State private var keyboard = false
    @State private var newMeeting = false
    @State private var permitSpeech = false
    @State private var permitCaptions = false
    @AppStorage("v022.customGlossary") private var glossary = Data()

    init(model: MeetingModel) {
        self.model = model
        live = model.conversation
        writer = model.writer
    }

    private var ended: Bool { model.phase == .idle && model.meetingStartedAt != nil && !setup }
    private var home: Bool { model.phase == .idle && !ended || model.phase == .preparing }
    private func clearGrants() { permitSpeech = false; permitCaptions = false }
    private func updatePower() {
        UIApplication.shared.isIdleTimerDisabled = scenePhase == .active && model.phase == .running
    }
    private func start() {
        guard model.canStart, scenePhase == .active else { return }
        model.authorized = true
        model.start(speech: permitSpeech, captions: permitCaptions)
    }

    var body: some View {
        GeometryReader { geo in
            let wide = MeetingLayoutPolicy.usesLandscape(width: Double(geo.size.width), height: Double(geo.size.height))
            if home {
                MeetingLobby(model: model, tool: $tool, wide: wide, grants: permitSpeech || permitCaptions,
                             start: start, back: { setup = false; clearGrants() })
            } else if ended {
                finished
            } else {
                room(wide: wide)
            }
        }
        .tint(accent)
        .background(surface.ignoresSafeArea())
        .task {
            guard !loaded else { return }
            loaded = true
            model.refreshResources()
        }
        .onChange(of: model.phase) { before, after in
            updatePower()
            if after == .running && before != .resuming {
                setup = false
                clearGrants()
            }
            if after == .idle && before != .preparing { tool = nil }
        }
        .onChange(of: writer.serviceRevision) { _, _ in clearGrants() }
        .onChange(of: model.kind) { _, _ in clearGrants() }
        .onChange(of: model.selectedDevice) { _, _ in clearGrants() }
        .onChange(of: scenePhase) { _, phase in
            updatePower()
            if phase == .active {
                model.foreground()
                if home && model.phase == .idle { model.refreshResources() }
            }
            if phase == .background {
                keyboard = false
                clearGrants()
                model.background()
                newMeeting = false
                if tool == .grants { tool = nil }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        .sheet(item: $tool) { item in destination(item).tint(accent) }
        .sheet(item: $model.correction) { edit in CaptionEditor(model: model, edit: edit).tint(accent) }
        .alert("准备新会议？", isPresented: $newMeeting) {
            Button("取消", role: .cancel) {}
            Button("去准备") {
                if model.kind == .microphone { model.selectInput(.external) }
                setup = true
                clearGrants()
                model.refreshResources()
            }
        } message: {
            Text("新会议成功开始后才会清除上场临时字幕与发言。需要保留时，请先保存会议。")
        }
    }

    @ViewBuilder private func destination(_ item: MeetingTool) -> some View {
        switch item {
        case .save: SaveMeetingView(model: model)
        case .archive: MeetingArchiveView(writer: writer)
        case .resources: Resources(model: model)
        case .glossary: GlossaryView(data: $glossary, meeting: model)
        case .diagnostics: DiagnosticsView(model: model)
        case .meter:
            MeterTool(initial: model.kind, selection: model.wiredSelection) { model.chooseWired($0) }
        case .settings: ConferenceSettings(model: model)
        case .grants:
            SessionGrants(model: model, speech: home ? permitSpeech : live.speechAllowed,
                          captions: home ? permitCaptions : live.captionsAllowed) { speech, captions in
                guard scenePhase == .active else { return }
                if home {
                    permitSpeech = speech
                    permitCaptions = captions
                } else if model.phase == .running {
                    live.setGrants(speech: speech, captions: captions)
                }
            }
        }
    }

    private var finished: some View {
        VStack(spacing: 0) {
            HStack {
                Button { tool = .archive } label: { Image(systemName: "archivebox").frame(width: 44,height: 44) }
                    .accessibilityLabel("已保存的会议")
                Spacer()
                Text("会议已结束").font(.headline)
                Spacer()
                Text(clockText(model.elapsed)).monospacedDigit().font(.caption)
                Button { tool = .settings } label: { Image(systemName: "gearshape").frame(width: 44, height: 44) }
                    .accessibilityLabel("设置")
            }.padding(.horizontal)
            Divider()
            if let error = model.errorMessage { notice(error) }
            CaptionStream(model: model, live: live, ended: true)
            Divider()
            HStack(spacing: 14) {
                Button { newMeeting = true } label: {
                    Label("新会议", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(.bordered).disabled(model.busy)
                Button { tool = .save } label: {
                    Label("保存会议", systemImage: "archivebox").frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(.borderedProminent).tint(brand).disabled(!model.canSaveMeeting)
            }.frame(maxWidth: 520).padding(12)
        }
    }

    private func room(wide: Bool) -> some View {
        let typing = keyboard && tool == nil && model.correction == nil && !live.expanded
        return VStack(spacing: 0) {
            header(wide)
            Divider()
            if let message = model.errorMessage ?? model.aiNotice {
                notice(message)
            } else if model.phase == .paused {
                notice("已暂停收音，点继续后重新核对原音源。")
            } else if !model.translationStatus.isReady && !typing {
                notice("日中翻译资源未就绪，日语字幕仍会保留。")
            }
            GeometryReader { area in
                let side = wide
                let length = side ? area.size.width : area.size.height
                let fraction = MeetingLayoutPolicy.captionShare(side: side, expanded: live.expanded)
                let part = max(0, min((length - 1) * fraction, length - (side ? 230 : typing ? 136 : 164)))
                let layout = side ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    CaptionStream(model: model, live: live)
                        .frame(width: side ? part : nil, height: side ? nil : part)
                    Rectangle().fill(Color.secondary.opacity(0.18))
                        .frame(width: side ? 1 : nil, height: side ? nil : 1)
                    SpeakingPane(live: live, writer: writer, wide: side, typing: typing)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(accent.opacity(0.045))
                }
            }
        }
    }

    private func notice(_ message: String) -> some View {
        Label(message, systemImage: "info.circle").font(.footnote)
            .fixedSize(horizontal: false, vertical: true).padding(6)
            .frame(maxWidth: .infinity).background(Color.orange.opacity(0.12))
    }

    private func header(_ wide: Bool) -> some View {
        HStack(spacing: wide ? 13 : 4) {
            if wide {
                MeetingLogo()
                Divider().frame(height: 23)
            }
            InputLevel(metrics: model.audio.metrics, running: model.phase == .running)
            Text(model.kind == .external ? (wide ? "外接音频" : "外接") : "练习")
                .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(clockText(model.elapsed)).monospacedDigit().font(.subheadline).lineLimit(1)
            }
            Button { tool = .grants } label: {
                HStack(spacing: 3) {
                    if live.captionsAllowed || live.speechAllowed {
                        Image(systemName: "sparkles")
                        Text(wide ? "AI 增强" : "AI")
                    } else { Text("本地") }
                }
                    .font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 5)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9)).frame(minWidth: 44, minHeight: 44)
            }.accessibilityLabel("本场 AI 授权").disabled(model.phase != .running)
            Spacer(minLength: 0)
            MeetingControls(model: model)
            if wide { Divider().frame(height: 23) }
            Button { tool = .settings } label: { Image(systemName: "gearshape").frame(width: 44,height: 44) }
                .accessibilityLabel("设置")
        }.padding(.horizontal, wide ? 12 : 6).padding(.vertical, 3)
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}

struct MeetingLogo: View {
    var body: some View {
        Label("KikuMeet", systemImage: "waveform").font(.title3.bold()).foregroundStyle(accent)
    }
}

private struct InputLevel: View {
    let metrics: AudioMetrics
    let running: Bool
    var body: some View {
        let heights: [Double] = [7, 15, 11, 19, 8]
        let level = running ? min(1.0, max(0.0,(metrics.rmsDB + 62) / 54)) : 0
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().frame(width: 2.5, height: CGFloat(3 + level * heights[i]))
            }
        }.foregroundStyle(accent).accessibilityElement(children: .ignore)
            .accessibilityLabel(running ? "音量 \(Int(metrics.rmsDB)) 分贝" : "收音已停止")
    }
}
