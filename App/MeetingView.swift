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

    private var quoteTranslation: String? {
        guard let quote = live.page.question, let row = model.transcript.row(id: quote.id),
              row.revision == quote.revision, case .translated(let text) = row.translation else { return nil }
        return text
    }

    private func room(wide: Bool) -> some View {
        let typing = keyboard && tool == nil && model.correction == nil && !live.expanded
        return VStack(spacing: 0) {
            header(wide)
            Divider()
            if let message = model.errorMessage ?? model.aiNotice {
                notice(message)
            } else if model.phase != .paused && model.phase != .pausing && !model.translationStatus.isReady && !typing {
                notice("日中翻译资源未就绪，日语字幕仍会保留。")
            }
            GeometryReader { area in
                let side = wide
                let length = side ? area.size.width : area.size.height
                let quoting = live.answering && !live.browsing && !typing && !live.expanded
                let fraction = MeetingLayoutPolicy.captionShare(side: side, expanded: live.expanded,
                                                                 quoting: quoting, fullQuote: live.quoteExpanded)
                let part = max(0, min((length - 1) * fraction, length - (side ? 230 : typing ? 136 : 164)))
                let layout = side ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    CaptionStream(model: model, live: live)
                        .frame(width: side ? part : nil, height: side ? nil : part)
                    Rectangle().fill(Color.secondary.opacity(0.18))
                        .frame(width: side ? 1 : nil, height: side ? nil : 1)
                    SpeakingPane(live: live, writer: writer, wide: side, typing: typing,
                                 quoteTranslation: quoteTranslation,
                                 roomy: (side ? area.size.height : length - part - 1) >= 300)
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
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if wide {
                    statusRow(wide: true, compact: true)
                    Divider().frame(height: 20)
                } else {
                    Text("实时会议").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                }
                // Keep the confirmation alert attached to the same controls across rotation.
                MeetingControls(model: model, style: wide ? .landscape : .portrait)
            }
            if !wide {
                ViewThatFits(in: .horizontal) {
                    statusRow(wide: false, compact: false)
                    statusRow(wide: false, compact: true)
                }
            }
        }
        .padding(.leading, 16).padding(.trailing, wide ? 12 : 8)
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private func statusRow(wide: Bool, compact: Bool) -> some View {
        let running = model.phase == .running
        let external = model.kind == .external
        return HStack(spacing: wide ? 12 : 8) {
            HStack(spacing: 5) {
                InputLevel(metrics: model.audio.metrics, phase: model.phase, wide: wide)
                if !wide {
                    Text(running ? "收音中" : model.status)
                        .foregroundStyle(running ? accent : Color.secondary)
                }
            }.fixedSize()
            HStack(spacing: 4) {
                Image(systemName: external ? "cable.connector" : "mic.fill")
                if !compact { Text(external ? "外接音频" : "麦克风") }
            }
            .foregroundStyle(wide ? accent : Color.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(external ? "外接音频" : "手机麦克风")
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(meetingClockText(model.elapsed)).monospacedDigit()
            }.fixedSize()
            Spacer(minLength: 0)
            headerTools(wide: wide, compact: compact)
        }
        .font(.subheadline.weight(.medium))
    }

    private func headerTools(wide: Bool, compact: Bool) -> some View {
        let authorized = live.captionsAllowed || live.speechAllowed
        let tint = authorized ? accent : Color.secondary
        return HStack(spacing: 4) {
            Button { tool = .grants } label: {
                HStack(spacing: 5) {
                    Image(systemName: authorized ? "checkmark.circle.fill" : "sparkles")
                    Text(compact ? "AI" : "AI 增强")
                    if !compact { Image(systemName: "chevron.down").font(.caption.bold()) }
                }
                .font(wide ? .body : .footnote.weight(.medium))
                .foregroundStyle(tint)
                .padding(.horizontal, compact ? 4 : 10).padding(.vertical, 5)
                .overlay {
                    if !wide { Capsule().strokeBorder(tint.opacity(0.5), lineWidth: 1) }
                }
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("本场 AI 授权")
            .accessibilityValue(authorized ? "本场已授权" : "未开启")
            .disabled(model.phase != .running)
            Button { tool = .settings } label: {
                Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44)
            }.accessibilityLabel("设置")
        }
    }
}

func meetingClockText(_ seconds: TimeInterval) -> String {
    let time = clockText(seconds)
    return time.hasPrefix("00:") ? String(time.dropFirst(3)) : time
}

struct MeetingLogo: View {
    var body: some View {
        Label("KikuMeet", systemImage: "waveform").font(.title3.bold()).foregroundStyle(accent)
    }
}

private struct InputLevel: View {
    let metrics: AudioMetrics
    let phase: MeetingModel.Phase
    let wide: Bool
    var body: some View {
        let running = phase == .running
        let paused = phase == .paused || phase == .pausing
        let level = running ? min(1.0, max(0.0,(metrics.rmsDB + 62) / 54)) : 0
        Group {
            if wide && paused {
                Image(systemName: "pause.circle.fill").font(.body)
                    .foregroundStyle(.orange).frame(width: 20.5)
            } else if wide {
                let heights: [Double] = [7, 15, 11, 19, 8]
                HStack(spacing: 2) {
                    ForEach(0..<5, id: \.self) { i in
                        Capsule().frame(width: 2.5, height: CGFloat(3 + level * heights[i]))
                    }
                }.foregroundStyle(running ? accent : Color.secondary)
            } else {
                Circle().fill(paused ? Color.orange : (running ? Color.green : Color.secondary))
                    .frame(width: 9, height: 9).scaleEffect(CGFloat(0.85 + level * 0.35))
            }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(running ? "音量 \(Int(metrics.rmsDB)) 分贝" : (paused ? phase.rawValue : "收音已停止"))
            .accessibilityHidden(!wide && !running)
    }
}
