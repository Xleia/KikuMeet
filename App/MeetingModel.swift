import Foundation
import Combine
import AVFoundation
import Speech
import Translation
import CoreMedia

@MainActor final class MeetingModel: ObservableObject {
    enum Mode: String, CaseIterable { case demo = "模拟", meter = "音源测试", live = "实时字幕" }
    enum Phase: String {
        case idle = "未开始", preparing = "准备中", running = "采集中"
        case pausing = "暂停中", paused = "已暂停", resuming = "恢复中", stopping = "释放中"
    }
    let assistant: MeetingAssistant
    let writer: ExpressionModel
    let conversation: LiveConversation
    private let services: ExpressionServices
    private let defaults: UserDefaults
    private var enhancements: [WorkToken: Task<Void,Never>] = [:]
    @Published private(set) var aiNotice: String?
    var glossary: [GlossaryEntry] { ITGlossary.decode(defaults.data(forKey: "v022.customGlossary") ?? Data()) }
    @Published private(set) var mode: Mode = .live
    @Published private(set) var kind: InputKind = .microphone
    @Published private(set) var selectedDevice: AudioPortInfo?
    @Published private(set) var inputProfile: InputProfile = .measurement
    @Published private(set) var inputGain = InputGain()
    @Published var rememberWiredGain = true
    @Published private(set) var savedWiredGain: InputGain?
    @Published private(set) var peakBeforeGainChange: Double?
    @Published private(set) var diagnostics = AudioDiagnostics()
    var inputConfirmed: Bool { kind == .microphone || selectedDevice?.identity?.kind == .external }
    var wiredSelection: WiredSelection? {
        guard kind == .external, let selectedDevice else { return nil }
        return WiredSelection(device: selectedDevice, profile: inputProfile, gain: inputGain)
    }
    @Published var authorized = false
    @Published var demoIndex = 1
    @Published var fastCaptions = true
    @Published var terminology = true
    @Published var quickChinese = true
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var meetingStartedAt: Date?
    @Published private(set) var meetingID = UUID()
    @Published private(set) var timeline = MeetingTimeline()
    private var inBackground = false
    @Published private(set) var audio = AudioSnapshot()
    // Notify before in-place mutations without publishing a second copy of
    // the entire transcript and its ID index on every recognition event.
    private(set) var transcript: Transcript
    @Published private(set) var previewTranslation = PreviewTranslation()
    @Published private(set) var speechStatus: ResourceStatus = .unchecked
    @Published private(set) var translationStatus: ResourceStatus = .unchecked
    @Published private(set) var modelStatus: ResourceStatus = .unchecked
    @Published private(set) var permissionStatus: MicrophonePermission = .undetermined
    @Published private(set) var errorMessage: String?
    @Published private(set) var translationError: String?
    @Published private(set) var translationResourceError: String?
    @Published private(set) var translationMS: Double?
    @Published private(set) var translationLatency = LatencyWindow()
    @Published private(set) var translationWait = LatencyWindow()
    // Mutate the FIFO in place. Publishing the entire value copies its backing
    // collections on each enqueue. UI observers need only the two counts.
    private var translationWork = TranslationWorkQueue()
    @Published private(set) var pendingCount = 0
    @Published private(set) var inFlightCount = 0
    private func publishQueueCounts() {
        if pendingCount != translationWork.pending.count { pendingCount = translationWork.pending.count }
        if inFlightCount != translationWork.inFlight.count { inFlightCount = translationWork.inFlight.count }
    }
    private var enqueuedAt: [WorkToken: TimeInterval] = [:]
    @Published private(set) var preparingTranslation = false
    @Published private(set) var checkingResources = false

    private let capture = AudioCapture()
    private let translator: any TextTranslationService
    private var runID: UUID?
    private var assembler = CaptionAssembler()
    private var fragmentTimer: Task<Void, Never>?
    var rawFinalCount: Int { assembler.callbacks }
    @Published var correction: CaptionDraft?
    private let uptime: () -> TimeInterval
    private var previousMetrics = AudioMetrics()
    private var analyzer: SpeechAnalyzer?
    private var inputs: AsyncStream<AnalyzerInput>.Continuation?
    private var startTask: Task<Void, Never>?
    private var resultTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var drainTask: Task<Void, Never>?
    private var drainTimeout: Task<Void, Never>?
    private var tailWorker: Task<Void, Never>?
    private var drainingAt: TimeInterval?
    private var previewTask: Task<Void, Never>?
    private var translations: [WorkToken: Task<Void, Never>] = [:]
    private var resourceTask: Task<Void, Never>?
    private var resourceID: UUID?
    private var translationPrepID: UUID?

    init(transcript: Transcript = Transcript(), initialInput: InputKind = .microphone, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         defaults: UserDefaults = .standard, services: ExpressionServices = ExpressionServices(),
         translator: any TextTranslationService = AppleTranslation()) {
        self.translator = translator
        self.services = services
        self.defaults = defaults
        let conversation = LiveConversation(services: services)
        self.conversation = conversation
        let assistant = MeetingAssistant(services: services, defaults: defaults)
        self.assistant = assistant
        writer = ExpressionModel(services: services, defaults: defaults) { [weak assistant, weak conversation] in
            conversation?.setGrants(speech: false, captions: false)
            assistant?.revoke()
        }
        self.uptime = uptime
        self.transcript = transcript
        self.kind = initialInput
        conversation.cancelEnhancements = { [weak self] in self?.cancelEnhancements() }
    }

    var canStart: Bool { !busy && speechStatus.isReady && inputConfirmed }
    var busy: Bool { phase != .idle || checkingResources || preparingTranslation || !translationWork.isEmpty }
    var languageReady: Bool { speechStatus.isReady && translationStatus.isReady }
    var elapsed: TimeInterval { timeline.elapsed(at: uptime()) }
    var status: String {
        if phase == .idle && meetingStartedAt != nil { return "已结束" }
        return phase.rawValue
    }
    func selectInput(_ newKind: InputKind) {
        guard !busy, kind != newKind else { return }
        kind = newKind
        resetSelection(profile: .measurement)
    }
    private func resetSelection(profile: InputProfile) {
        inputProfile = profile
        inputGain = InputGain()
        rememberWiredGain = true
        savedWiredGain = nil
        peakBeforeGainChange = nil
        selectedDevice = nil
        authorized = false
        if mode == .meter {
            errorMessage = nil
            audio = AudioSnapshot()
            diagnostics = AudioDiagnostics()
        }
    }
    func selectProfile(_ profile: InputProfile) {
        guard mode == .meter, !busy, kind == .external, inputProfile != profile else { return }
        resetSelection(profile: profile)
    }

    // Only a fresh user choice loads saved values. A handoff carries its own tested gain.
    func selectWiredDevice(_ device: AudioPortInfo) {
        chooseWired(WiredSelection(device: device, profile: inputProfile), loadSavedGain: true)
    }

    @discardableResult
    func chooseWired(_ selection: WiredSelection, loadSavedGain: Bool = false) -> Bool {
        guard !busy, !inBackground, selection.device.identity?.kind == .external else { return false }
        let preference = WiredGainStore(device: selection.device, defaults: defaults)?.load()
        kind = .external
        inputProfile = selection.profile
        inputGain = loadSavedGain ? (preference?.gain ?? InputGain()) : selection.gain
        peakBeforeGainChange = nil
        selectedDevice = selection.device
        authorized = false
        errorMessage = nil
        if mode == .meter {
            audio = AudioSnapshot()
            rememberWiredGain = preference?.remember ?? true
            savedWiredGain = preference?.gain
        }
        return true
    }

    var verifiedWiredSelection: WiredSelection? {
        guard mode == .meter, !inBackground, phase == .running || phase == .idle,
              errorMessage == nil, let choice = wiredSelection,
              choice.verified(by: diagnostics, sample: audio) else { return nil }
        return choice
    }

    func confirmWiredSelection(_ apply: (WiredSelection) -> Bool) -> Bool {
        guard let choice = verifiedWiredSelection else { return false }
        stop()
        guard verifiedWiredSelection == choice, apply(choice) else { return false }
        WiredGainStore(device: choice.device, defaults: defaults)?.save(choice.gain, remember: rememberWiredGain)
        return true
    }

    func resetWiredGain() {
        guard mode == .meter, kind == .external, !inBackground, selectedDevice != nil else { return }
        if phase == .running {
            adjustWiredGain(InputGain())
        } else if !busy {
            // A rejected preset must be recoverable without reopening it first.
            inputGain = InputGain()
            audio = AudioSnapshot()
            peakBeforeGainChange = nil
            errorMessage = nil
        }
    }

    func adjustWiredGain(_ requested: InputGain) {
        guard mode == .meter, phase == .running, authorized, !inBackground,
              kind == .external, let id = runID, diagnostics.matched,
              let expected = selectedDevice?.identity, audio.identity == expected,
              diagnostics.requested == expected, requested != inputGain else { return }
        do {
            let accepted = try capture.adjustGain(requested)
            if accepted.device != inputGain.device {
                peakBeforeGainChange = audio.metrics.wired?.recentPeak
            }
            inputGain = accepted
        } catch { captureFailed(id, error.localizedDescription) }
    }

    func probeInputs() {
        guard mode == .meter, !busy, !inBackground else { return }
        resetSelection(profile: inputProfile)
        let id = UUID()
        runID = id
        phase = .preparing
        startTask = Task { [weak self] in
            guard let self, self.runID == id else { return }
            do {
                try await self.capture.probe(kind: self.kind, profile: self.inputProfile,
                    update: { [weak self] in self?.diagnostics = $0 },
                    onFailure: { [weak self] reason in self?.captureFailed(id, reason) })
                guard self.runID == id else { return }
                self.releaseInput(keepingMeeting: false)
            } catch {
                guard self.runID == id else { return }
                self.interrupt(reason: error.localizedDescription)
            }
        }
    }
    private func captureFailed(_ id: UUID, _ reason: String) {
        guard runID == id else { return }
        capture.stop(failure: reason)
        interrupt(reason: reason)
    }
    var version: String {
        "v" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
    }
    var diagnosticVersion: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }
    var demo: DemoLine { DemoLine.lines[demoIndex % DemoLine.lines.count] }
    func switchMode(_ newMode: Mode) {
        guard !busy else { return }
        clear(); mode = newMode; authorized = false; errorMessage = nil
    }
    func refreshResources(downloadSpeech: Bool = false) {
        let fast = fastCaptions, terminology = self.terminology
        refreshResources(downloadSpeech: downloadSpeech, checkSpeech: {
            let module = try await SpeechResources.module(fast: fast, terminology: terminology)
            try Task.checkCancellation()
            let status = await AssetInventory.status(forModules: [module])
            try Task.checkCancellation()
            if downloadSpeech, status != .installed {
                try await SpeechResources.prepare(module)
                return .installed
            }
            return Self.speechResource(status)
        }, checkTranslation: { await AppleTranslation.status() })
    }
    @discardableResult
    func refreshResources(downloadSpeech: Bool = false,
                          checkSpeech: @escaping @MainActor () async throws -> ResourceStatus,
                          checkTranslation: @escaping @MainActor () async -> LanguageAvailability.Status) -> Task<Void, Never>? {
        guard !busy else { return nil }
        checkingResources = true
        if downloadSpeech { speechStatus = .preparing("准备日语资源中…") }
        let id = UUID(); resourceID = id
        resourceTask = Task { [weak self] in
            guard let self, self.resourceID == id else { return }
            defer { if self.resourceID == id { self.resourceID = nil; self.checkingResources = false; self.resourceTask = nil } }
            self.modelStatus = AppleReplies.status
            self.permissionStatus = Self.microphonePermission()
            do {
                let status = try await checkSpeech()
                guard self.resourceID == id else { return }
                self.speechStatus = status
            } catch {
                guard self.resourceID == id else { return }
                self.speechStatus = .unavailable("不可用：\(error.localizedDescription)")
            }
            let status = await checkTranslation()
            guard self.resourceID == id else { return }
            self.updateTranslationResource(status)
        }
        return resourceTask
    }
    private func cancelResourceCheck() {
        guard checkingResources else { return }
        resourceID = nil
        resourceTask?.cancel()
        resourceTask = nil
        checkingResources = false
        speechStatus = .unavailable("检查已取消，请重新检查")
    }
    private func updateTranslationResource(_ status: LanguageAvailability.Status) {
        translationStatus = Self.translationResource(status)
        translationResourceError = nil
    }
    private static func microphonePermission() -> MicrophonePermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        case .undetermined: return .undetermined
        @unknown default: return .unknown
        }
    }
    private static func speechResource(_ status: AssetInventory.Status) -> ResourceStatus {
        switch status {
        case .installed: return .installed
        case .supported: return .unavailable("支持，待下载")
        case .downloading: return .preparing("系统下载中")
        case .unsupported: return .unavailable("不支持")
        @unknown default: return .unavailable("未知状态")
        }
    }
    private static func translationResource(_ status: LanguageAvailability.Status) -> ResourceStatus {
        switch status {
        case .installed: return .installed
        case .supported: return .unavailable("支持，待下载")
        case .unsupported: return .unavailable("不支持 ja → zh-Hans")
        @unknown default: return .unavailable("未知状态")
        }
    }
    // SwiftUI owns this session for the lifetime of its translationTask.
    // Only the request ID and status/error values cross to the main actor.
    nonisolated func prepareTranslation(using session: TranslationSession) async {
        await prepareTranslationResources {
            try await session.prepareTranslation()
            try Task.checkCancellation()
            return await AppleTranslation.status()
        }
    }
    nonisolated func prepareTranslationResources(_ prepare: () async throws -> LanguageAvailability.Status) async {
        guard let id = await beginTranslationPreparation() else { return }
        do {
            try Task.checkCancellation()
            let status = try await prepare()
            await finishTranslationPreparation(id, result: .success(status))
        } catch {
            await finishTranslationPreparation(id, result: .failure(error))
        }
    }
    private func beginTranslationPreparation() -> UUID? {
        guard !busy, !Task.isCancelled else { return nil }
        let id = UUID()
        translationPrepID = id
        preparingTranslation = true
        translationResourceError = nil
        translationStatus = .preparing("检查语言资源，等待系统确认…")
        return id
    }
    private func finishTranslationPreparation(_ id: UUID, result: Result<LanguageAvailability.Status, Error>) {
        guard translationPrepID == id else { return }
        guard !Task.isCancelled else { cancelTranslationPreparation(); return }
        translationPrepID = nil
        preparingTranslation = false
        switch result {
        case .success(let status):
            updateTranslationResource(status)
            if status == .unsupported { translationResourceError = "当前设备不支持 ja → zh-Hans。保留日语字幕。" }
            else if status != .installed { translationResourceError = "资源仍未就绪。联网后重新准备。" }
        case .failure(let error):
            translationStatus = .unavailable("准备未完成")
            translationResourceError = "准备失败：\(error.localizedDescription)。可重新准备。"
        }
    }
    func cancelTranslationPreparation() {
        guard translationPrepID != nil else { return }
        translationPrepID = nil
        preparingTranslation = false
        translationStatus = .unavailable("准备已取消，请重新检查")
    }
    func start(speech: Bool = false, captions: Bool = false) {
        let revision = writer.serviceRevision
        openDevice(resuming: false, onStart: { [weak self] in
            guard let self, self.writer.serviceRevision == revision, self.writer.config.enabled else { return }
            self.conversation.setGrants(speech: speech, captions: captions)
        })
    }
    func resume() { openDevice(resuming: true) }

    private func openDevice(resuming: Bool, onStart: (@MainActor () -> Void)? = nil) {
        let chosenMode = mode, chosenKind = kind, fast = fastCaptions
        let required = resuming ? audio.identity : selectedDevice?.identity
        launch(resuming: resuming, onStart: onStart) { [weak self] id in
            guard let self else { throw CancellationError() }
            guard !resuming || required != nil else { throw AppFailure("无法核验原音源，请结束后另开会议。") }
            guard chosenKind != .external || required?.kind == .external else { throw AudioInputIssue.unconfirmed }
            if chosenMode == .meter {
                self.audio = AudioSnapshot()
                self.peakBeforeGainChange = nil
            }
            let snapshot = try await self.openCapture(id, chosenMode, chosenKind, fast, required)
            guard self.capture.isAccepting else { throw AppFailure("启动时音源已停止。") }
            return snapshot
        }
    }

    typealias OpenInput = @MainActor (UUID) async throws -> AudioSnapshot
    @discardableResult
    func start(using open: @escaping OpenInput) -> Task<Void, Never>? {
        launch(resuming: false, using: open)
    }
    @discardableResult
    func resume(using open: @escaping OpenInput) -> Task<Void, Never>? {
        launch(resuming: true, using: open)
    }

    // Commit a new meeting or a resumed audio run only after the input opens.
    @discardableResult
    private func launch(resuming: Bool, onStart: (@MainActor () -> Void)? = nil, using open: @escaping OpenInput) -> Task<Void, Never>? {
        guard !inBackground else { return nil }
        if resuming {
            guard phase == .paused, mode == .live else { return nil }
        } else {
            guard mode != .demo, authorized, !busy else { return nil }
        }
        let id = UUID(), live = mode == .live
        errorMessage = nil
        runID = id
        phase = resuming ? .resuming : .preparing
        let task = Task { [weak self] in
            guard let self, self.runID == id else { return }
            do {
                try Task.checkCancellation()
                var snapshot = try await open(id)
                guard self.runID == id else { return }
                try Task.checkCancellation()
                if resuming {
                    guard let original = self.audio.identity, original.kind == self.kind,
                          RouteGuard(expected: original).permits(snapshot.identity) else {
                        throw AppFailure("音源与本场不一致。请接回原设备再继续。")
                    }
                    self.previousMetrics = self.audio.metrics
                    snapshot.metrics = snapshot.metrics.addingTotals(from: self.previousMetrics)
                    let offset = self.elapsed
                    self.transcript.resumeRecognition(id, elapsed: offset)
                } else {
                    self.resetMeeting(liveID: live ? id : nil)
                    if live { self.assistant.began() }
                }
                self.authorized = true
                self.audio = snapshot
                self.timeline.start(at: self.uptime())
                self.phase = .running
                if live {
                    self.conversation.resume()
                    onStart?()
                }
                self.startTask = nil
            } catch {
                guard self.runID == id else { return }
                self.interrupt(reason: error.localizedDescription)
            }
        }
        startTask = task
        return task
    }

    private func openCapture(_ id: UUID, _ chosenMode: Mode, _ chosenKind: InputKind, _ fast: Bool, _ required: InputIdentity?) async throws -> AudioSnapshot {
        var format: AVAudioFormat?
        var module: SpeechTranscriber?
        let enhanced = terminology
        // Do not download implicitly while capturing. Resource preparation is explicit.
        if chosenMode == .live {
            let speech = try await SpeechResources.module(fast: fast, terminology: enhanced)
            guard self.runID == id, !Task.isCancelled else { throw CancellationError() }
            let status = await AssetInventory.status(forModules: [speech])
            guard self.runID == id else { throw CancellationError() }
            self.speechStatus = Self.speechResource(status)
            guard status == .installed else { throw AppFailure("日语识别资源未就绪。请在会议结束后点「准备日语资源」，联网下载再重试。") }
            guard let compatible = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [speech]) else { throw AppFailure("没有兼容的识别音频格式。") }
            guard self.runID == id else { throw CancellationError() }
            module = speech; format = compatible
            let translationState = await AppleTranslation.status()
            guard self.runID == id else { throw CancellationError() }
            self.updateTranslationResource(translationState)
            self.modelStatus = AppleReplies.status
        }
        // Permission is requested only for the explicit capture action, not demo or resource checks.
        let granted = await AVAudioApplication.requestRecordPermission()
        guard self.runID == id else { throw CancellationError() }
        self.permissionStatus = Self.microphonePermission()
        guard granted else { throw AppFailure("麦克风权限被拒绝。打开系统设置 → KikuMeet 会议助手 → 麦克风，授权后重试。") }
        try Task.checkCancellation()
        if let module, let format {
            let localAnalyzer = SpeechAnalyzer(modules: [module]); self.analyzer = localAnalyzer
            let (stream, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(64))
            self.inputs = input
            try await localAnalyzer.prepareToAnalyze(in: format)
            guard self.runID == id, !Task.isCancelled else { throw CancellationError() }
            self.resultTask = Task { [weak self] in
                do {
                    for try await result in module.results {
                        guard !Task.isCancelled, let self, self.runID == id else { return }
                        let candidates = enhanced && result.isFinal
                            ? result.alternatives.prefix(5).map { String($0.characters) } : []
                        self.receive(id, result.range, result.text, result.isFinal, alternatives: candidates)
                    }
                    if let self, self.runID == id, self.drainingAt == nil, !Task.isCancelled { self.interrupt(reason: "识别结果流提前结束。") }
                } catch {
                    if let self, self.runID == id, !Task.isCancelled { self.interrupt(reason: "识别失败：\(error.localizedDescription)") }
                }
            }
            try await localAnalyzer.start(inputSequence: stream)
            guard self.runID == id, !Task.isCancelled else { throw CancellationError() }
        }
        guard self.runID == id, !Task.isCancelled else { throw CancellationError() }
        return try await capture.start(kind: chosenKind, required: required, profile: inputProfile, gain: inputGain,
            update: { [weak self] in self?.diagnostics = $0 }, target: format, input: inputs,
            onMetrics: { [weak self] metrics in
                guard let self, self.runID == id, self.capture.isAccepting else { return }
                self.audio.metrics = metrics.addingTotals(from: self.previousMetrics)
            },
            onFailure: { [weak self] reason in self?.captureFailed(id, reason) })
    }
    private func receive(_ id: UUID, _ range: CMTimeRange, _ text: AttributedString, _ final: Bool,
                         alternatives: [String]) {
        let start = CMTimeGetSeconds(range.start), end = CMTimeGetSeconds(CMTimeRangeGetEnd(range))
        guard start.isFinite, end.isFinite, start >= 0, end > start, end < 86400 * 7 else { return }
        let span = AudioSpan(start: Int64((start * 1_000_000).rounded()), end: Int64((end * 1_000_000).rounded()))
        receive(RecognitionEvent(session: id, span: span, text: String(text.characters), final: final,
                                 alternatives: alternatives))
    }
    func receive(_ event: RecognitionEvent) {
        guard runID == event.session, (phase == .running && capture.isAccepting) || drainingAt != nil else { return }
        guard event.final else { publish(event); return }
        let previous = assembler.pending?.span
        let ready = assembler.accept(event, late: transcript.overlapsHistory(event))
        for final in ready { publish(final) }
        if previous == assembler.pending?.span { return }
        fragmentTimer?.cancel()
        guard assembler.pending != nil else { return }
        cancelPreview()
        let id = event.session
        let delay = CaptionAssembler.holdMS(for: assembler.pending?.text ?? "")
        fragmentTimer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard !Task.isCancelled, self?.runID == id else { return }
            self?.flushFragments(automatic: true)
        }
    }
    private func flushFragments(automatic: Bool = false) {
        fragmentTimer?.cancel()
        fragmentTimer = nil
        if let final = assembler.flush(), final.session == runID { publish(final, automatic: automatic) }
    }
    private func publish(_ event: RecognitionEvent, automatic: Bool = true) {
        let callbackTime = drainingAt.map { timeline.elapsed(at: $0) + uptime() - $0 } ?? elapsed
        // Provisional translation has its own revision token and never writes a final row.
        objectWillChange.send()
        let change = transcript.ingest(event, elapsed: callbackTime)
        if let token = change.translation {
            if change.invalidatesWork { cancelRetiredTranslations() }
            var current = token
            if terminology, let row = transcript.row(for: token), !row.userConfirmed,
               let replacement = LiveCorrection.replacement(for: row.japanese,
                    context: LockedQuestion(row, in: transcript).prior.joined(separator: " "), custom: glossary),
               let revised = transcript.autoCorrect(row, to: replacement) {
                current = revised
            }
            conversation.reconcile(transcript)
            translate(current)
            if automatic { enhance(current) }
        }
        syncPreview()
    }
    private func cancelPreview() {
        previewTranslation.clear()
        // Keep the task handle until its actual exit; a cancelled system request may still finish.
        previewTask?.cancel()
    }
    private func syncPreview() {
        guard assembler.pending == nil else { cancelPreview(); return }
        guard quickChinese, phase == .running, capture.isAccepting,
              translationStatus.isReady, let id = runID,
              transcript.provisional.count >= 6 else {
            if previewTranslation.token != nil { cancelPreview() }
            return
        }
        if previewTranslation.revise(session: id, japanese: transcript.provisional) {
            previewTask?.cancel()
        }
        schedulePreviewIfIdle()
    }
    private func schedulePreviewIfIdle() {
        guard quickChinese, phase == .running, capture.isAccepting,
              translationStatus.isReady, translationWork.isEmpty, previewTask == nil,
              let token = previewTranslation.token, token.session == runID,
              !previewTranslation.attempted else { return }
        previewTask = Task { [weak self] in
            guard let self else { return }
            defer { self.previewTask = nil; self.schedulePreviewIfIdle() }
            do {
                try await Task.sleep(for: .milliseconds(CaptionLanguageRules.previewDelayMS(token.japanese)))
                guard !Task.isCancelled, self.phase == .running, self.capture.isAccepting,
                      self.runID == token.session, self.translationWork.isEmpty,
                      self.previewTranslation.begin(token) else { return }
                let output = try await self.translator.translate(CaptionLanguageRules.translationInput(token.japanese))
                guard !Task.isCancelled, self.phase == .running, self.capture.isAccepting,
                      self.runID == token.session else { return }
                self.previewTranslation.complete(token, chinese: CaptionLanguageRules.naturalChinese(output, source: token.japanese))
            } catch {
                // A speculative failure never marks a stable translation as failed.
            }
        }
    }
    private func cancelRetiredTranslations() {
        let snapshot = transcript
        for (key, task) in enhancements where !snapshot.matches(key) { task.cancel(); enhancements[key] = nil }
        translationWork.discardPending(keeping: { snapshot.matches($0) })
        enqueuedAt = enqueuedAt.filter { snapshot.matches($0.key) }
        for (key, task) in translations where !snapshot.matches(key) {
            // Keep the slot occupied until SDK cancellation actually completes.
            task.cancel()
        }
    }
    private func translate(_ token: WorkToken) {
        guard transcript.matches(token), translationWork.enqueue(token) else { return }
        enqueuedAt[token] = ProcessInfo.processInfo.systemUptime
        cancelPreview()
        drainFinalTranslations()
    }
    private func drainFinalTranslations() {
        defer { publishQueueCounts() }
        guard phase != .preparing else { return }
        while let token = translationWork.next() {
            guard let row = transcript.row(for: token) else {
                translationWork.finish(token); enqueuedAt.removeValue(forKey: token); continue
            }
            let text = CaptionLanguageRules.translationInput(row.japanese)
            let queuedAt = enqueuedAt.removeValue(forKey: token) ?? ProcessInfo.processInfo.systemUptime
            translations[token] = Task { [weak self] in
                guard let self else { return }
                defer {
                    self.translations.removeValue(forKey: token)
                    self.translationWork.finish(token)
                    self.drainFinalTranslations()
                    self.syncPreview()
                }
                guard !Task.isCancelled, self.transcript.matches(token) else { return }
                let started = ProcessInfo.processInfo.systemUptime
                self.translationWait.add(max(0, started - queuedAt) * 1000)
                do {
                    let output = try await self.translator.translate(text)
                    let translated = CaptionLanguageRules.naturalChinese(output, source: text)
                    guard !Task.isCancelled,
                          self.completeTranslation(token, .translated(translated)) else { return }
                    let ms = (ProcessInfo.processInfo.systemUptime - started) * 1000
                    self.translationMS = ms
                    self.translationLatency.add(ms)
                    self.updateTranslationResource(.installed); self.translationError = nil
                } catch {
                    guard !Task.isCancelled,
                          self.completeTranslation(token, .failed(error.localizedDescription)) else { return }
                    self.translationMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
                    if error is MissingTranslationResources {
                        self.translationStatus = .unavailable("日中翻译暂不可用，请重新检查")
                    }
                    self.translationError = error.localizedDescription
                }
            }
        }
    }
    private func completeTranslation(_ token: WorkToken, _ result: TranslationState) -> Bool {
        objectWillChange.send()
        return transcript.complete(token, result)
    }
    func retry(_ row: Segment) {
        guard mode == .live, phase != .preparing, phase != .stopping, !preparingTranslation, !checkingResources else { return }
        objectWillChange.send()
        if phase == .idle { transcript.resumeTextWork() }
        if let token = transcript.retry(row.id) { translate(token); enhance(token) }
    }

    var canCorrect: Bool {
        mode == .live && !inBackground && !preparingTranslation && !checkingResources
            && (phase == .running || phase == .paused || phase == .idle)
    }
    func correct(_ row: Segment, to text: String) -> Bool {
        guard canCorrect, let current = transcript.row(id: row.id),
              current.revision == row.revision, current.recognitionConflict == row.recognitionConflict else { return false }
        objectWillChange.send()
        if phase == .idle { transcript.resumeTextWork() }
        guard let token = transcript.correct(row, to: text) else { return false }
        cancelRetiredTranslations()
        conversation.reconcile(transcript)
        translate(token)
        enhance(token)
        return true
    }

    private func cancelEnhancements() {
        for task in enhancements.values { task.cancel() }
        enhancements.removeAll()
        aiNotice = nil
    }

    /// Do not let a slow relay block the device FIFO. Drop enhancement work under load,
    /// never the original caption. Only a still-authorized revision may replace local text.
    private func enhance(_ token: WorkToken) {
        guard phase == .running, !inBackground, drainingAt == nil, conversation.enabled, conversation.captionsAllowed,
              writer.config.enabled, let row = transcript.row(for: token), row.recognitionConflict == nil else { return }
        guard enhancements.count < 2 else { aiNotice = "AI 忙碌，当前字幕使用本地翻译"; return }
        let snapshot = LockedQuestion(row, in: transcript)
        let context = LiveRequest.context(input: row.japanese, prior: Array(snapshot.prior.suffix(2)), custom: glossary)
        let request = LiveRequest(purpose: .translation, text: row.japanese, context: context)
        let settings = writer.config, revision = writer.serviceRevision, tier = writer.speed
        enhancements[token] = Task { [weak self, services] in
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self?.enhancements[token] = nil } }
            do {
                let text = try await services.live(request, settings, tier)
                let output = try request.checkedTranslation(text)
                guard let self, !Task.isCancelled, self.phase == .running, !self.inBackground,
                      self.writer.serviceRevision == revision, self.conversation.captionsAllowed,
                      let valid = self.transcript.row(for: token),
                      LockedQuestion(valid, in: self.transcript) == snapshot else { return }
                self.objectWillChange.send()
                if self.transcript.enhance(token, chinese: output) { self.aiNotice = nil }
            } catch {
                guard !Task.isCancelled, let self, self.transcript.matches(token) else { return }
                self.aiNotice = "AI 暂不可用，已保留本地字幕"
            }
        }
    }
    private func stopTextWork() {
        cancelPreview()
        objectWillChange.send()
        transcript.stop()
        translationWork.clearPending(); enqueuedAt.removeAll(); publishQueueCounts()
        for task in translations.values { task.cancel() }
        cancelEnhancements()
    }
    // Stop the tap synchronously. Keep only this run's result consumer alive until
    // both the analyzer and the results sequence have completed, or time out.
    private func drainInput(pausing: Bool) -> Bool {
        guard phase == .running, mode == .live, let id = runID,
              let analyzer, let results = resultTask, let input = inputs,
              let worker = capture.stop(drain: true) else { return false }
        tailWorker = worker
        startDrain(id, pausing: pausing) {
            await worker.value
            try Task.checkCancellation()
            input.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            await results.value
        }
        return true
    }

    func startDrain(_ id: UUID, pausing: Bool, timeout: Duration = .seconds(4),
                    finish: @escaping @MainActor () async throws -> Void) {
        guard runID == id, phase == .running else { return }
        conversation.suspend(revoke: !pausing)
        drainingAt = uptime()
        authorized = false
        phase = pausing ? .pausing : .stopping
        cancelPreview()
        cancelEnhancements()
        drainTimeout = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            self?.finishDrain(id, warning: "收尾超时，末句可能未定稿。")
        }
        drainTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                try await finish()
                self?.finishDrain(id, warning: nil)
            } catch {
                self?.finishDrain(id, warning: "识别未能完成收尾，请核对末句。")
            }
        }
    }

    private func finishDrain(_ id: UUID, warning: String?) {
        guard runID == id, let end = drainingAt else { return }
        flushFragments()
        let pausing = phase == .pausing
        errorMessage = warning ?? (transcript.provisional.isEmpty ? nil : "末句未定稿，未写入正式字幕。")
        if pausing {
            timeline.pause(at: end, reason: errorMessage, transcript: transcript)
        }
        transcript.pauseRecognition()
        if let old = analyzer, warning != nil { Task { await old.cancelAndFinishNow() } }
        analyzer = nil
        releaseInput(keepingMeeting: pausing)
        // Outstanding on-device translations can finish without reopening recognition.
        drainFinalTranslations()
    }

    func pause(reason: String? = nil) {
        guard phase == .running, mode == .live else { return }
        conversation.suspend(revoke: false)
        if reason == nil && drainInput(pausing: true) { return }
        flushFragments()
        timeline.pause(at: uptime(), reason: reason, transcript: transcript, preview: previewTranslation)
        errorMessage = reason
        transcript.pauseRecognition()
        cancelPreview()
        cancelEnhancements()
        // Final local translations may finish. Their tokens remain tied to this meeting.
        releaseInput(keepingMeeting: true)
    }

    func cancelOpening() {
        if phase == .resuming { releaseInput(keepingMeeting: true) }
        else if phase == .preparing { stop() }
    }

    func interrupt(reason: String) {
        if drainingAt != nil, let id = runID { finishDrain(id, warning: reason); return }
        switch phase {
        case .running where mode == .live: pause(reason: reason)
        case .resuming:
            errorMessage = reason
            releaseInput(keepingMeeting: true)
        case .running, .preparing: stop(reason: reason)
        default: break
        }
    }

    func stop(reason: String? = nil) {
        errorMessage = reason
        timeline.freeze(at: uptime())
        conversation.suspend(revoke: true)
        cancelResourceCheck()
        cancelTranslationPreparation()
        writer.suspend()
        assistant.stopped()
        if reason == nil {
            if drainingAt != nil { phase = .stopping; return }
            if drainInput(pausing: false) { return }
            if phase == .paused && !translationWork.isEmpty {
                releaseInput(keepingMeeting: false)
                return
            }
        }
        releaseInput(keepingMeeting: false)
        stopTextWork()
    }

    private func releaseInput(keepingMeeting: Bool) {
        flushFragments()
        runID = nil
        drainingAt = nil
        drainTimeout?.cancel(); drainTimeout = nil
        drainTask?.cancel(); drainTask = nil
        tailWorker?.cancel(); tailWorker = nil
        capture.stop()
        authorized = false
        startTask?.cancel(); startTask = nil; resultTask?.cancel(); resultTask = nil
        inputs?.finish(); inputs = nil
        if let old = analyzer {
            analyzer = nil
            cleanupTask = Task { [weak self] in
                await old.cancelAndFinishNow()
                guard let self else { return }
                self.cleanupTask = nil
                self.phase = self.phase == .pausing ? .paused : .idle
            }
        }
        // Ending while a pause is draining must never resurrect the paused meeting.
        if cleanupTask != nil { phase = keepingMeeting ? .pausing : .stopping }
        else { phase = keepingMeeting ? .paused : .idle }
    }

    func clear() {
        stop(reason: "清空本场")
        errorMessage = nil
        assistant.clear()
        resetMeeting()
    }
    private func resetMeeting(liveID: UUID? = nil) {
        objectWillChange.send()
        assembler = CaptionAssembler()
        correction = nil
        if let liveID { _ = transcript.begin(liveID) } else { transcript.clear() }
        writer.reset()
        conversation.reset()
        meetingStartedAt = liveID == nil ? nil : Date()
        timeline = MeetingTimeline(); previousMetrics = AudioMetrics(); meetingID = liveID ?? UUID()
        audio = AudioSnapshot(); translationLatency = LatencyWindow(); translationWait = LatencyWindow()
        translationMS = nil; translationError = nil
    }
    func foreground() { inBackground = false }

    func background() {
        inBackground = true
        writer.suspend()
        assistant.revoke(keepingAnswer: true)
        conversation.suspend(revoke: true)
        interrupt(reason: "应用已进入后台，采集已关闭。")
        if phase == .idle && !translationWork.isEmpty { stopTextWork() }
        cancelResourceCheck()
        cancelTranslationPreparation()
        authorized = false
    }
}
