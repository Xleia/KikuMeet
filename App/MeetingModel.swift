import Foundation
import Combine
import AVFoundation
import Speech
import Translation
import CoreMedia

@MainActor final class MeetingModel: ObservableObject {
    enum Mode: String, CaseIterable { case demo = "模拟", meter = "音源测试", live = "实时字幕" }
    enum Phase: String { case idle = "已停止", preparing = "准备中", running = "采集中", stopping = "释放中" }
    @Published var mode: Mode = .live
    @Published var kind: InputKind = .microphone
    @Published var authorized = false
    @Published var demoIndex = 1
    @Published var useModel = true
    @Published var fastCaptions = true
    @Published var quickChinese = false
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var meetingStartedAt: Date?
    @Published private(set) var meetingID = UUID()
    @Published private(set) var stoppedDuration: TimeInterval = 0
    @Published private(set) var audio = AudioSnapshot()
    @Published private(set) var transcript = Transcript()
    @Published private(set) var replies: [Reply] = []
    @Published private(set) var replyPin = ReplyPin()
    @Published private(set) var previewTranslation = PreviewTranslation()
    @Published private(set) var replySource = "固定句库"
    @Published private(set) var speechStatus = "未检查"
    @Published private(set) var translationStatus = "未检查"
    @Published private(set) var modelStatus = "未检查"
    @Published private(set) var permissionStatus = "未申请"
    @Published private(set) var errorMessage: String?
    @Published private(set) var translationError: String?
    @Published private(set) var generationError: String?
    @Published private(set) var translationMS: Double?
    @Published private(set) var translationLatency = LatencyWindow()
    @Published private(set) var translationWait = LatencyWindow()
    @Published private(set) var translationWork = TranslationWorkQueue()
    private var enqueuedAt: [WorkToken: TimeInterval] = [:]
    @Published private(set) var generationMS: Double?
    @Published private(set) var preparingTranslation = false
    @Published private(set) var checkingResources = false

    private let capture = AudioCapture()
    private let translator: any TextTranslationService = AppleTranslation()
    private var runID: UUID?
    private var captureStart: TimeInterval?
    private var analyzer: SpeechAnalyzer?
    private var inputs: AsyncStream<AnalyzerInput>.Continuation?
    private var startTask: Task<Void, Never>?
    private var resultTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var generationTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var translations: [WorkToken: Task<Void, Never>] = [:]
    private var resourceTask: Task<Void, Never>?
    private var resourceID: UUID?
    private var translationPrepID: UUID?

    var busy: Bool { phase != .idle || checkingResources || preparingTranslation || !translationWork.isEmpty }
    var languageReady: Bool { speechStatus == "已安装" && translationStatus == "已安装" }
    var elapsed: TimeInterval {
        if let captureStart { return max(0, ProcessInfo.processInfo.systemUptime - captureStart) }
        return stoppedDuration
    }
    func selectInput(_ newKind: InputKind) {
        guard !busy, kind != newKind else { return }
        kind = newKind; authorized = false
    }
    var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }
    var demo: DemoLine { DemoLine.lines[demoIndex % DemoLine.lines.count] }
    var currentReply: ReplySnapshot? {
        guard let row = transcript.segments.last else { return nil }
        return ReplySnapshot(row: row, replies: replies, source: replySource)
    }
    var visibleReply: ReplySnapshot? { replyPin.visible(current: currentReply) }
    func toggleReplyPin() {
        if replyPin.snapshot != nil { replyPin.clear() }
        else if let currentReply { replyPin.pin(currentReply) }
    }
    func switchMode(_ newMode: Mode) {
        guard !busy else { return }
        clear(); mode = newMode; authorized = false; errorMessage = nil
    }
    func refreshResources(downloadSpeech: Bool = false) {
        guard !busy else { return }
        checkingResources = true
        let id = UUID(); resourceID = id
        resourceTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.resourceID == id { self.resourceID = nil; self.checkingResources = false; self.resourceTask = nil } }
            self.modelStatus = AppleReplies.status
            self.permissionStatus = Self.permissionDescription()
            do {
                let module = try await SpeechResources.module(fast: self.fastCaptions)
                guard self.resourceID == id else { return }
                let status = await AssetInventory.status(forModules: [module])
                guard self.resourceID == id else { return }
                self.speechStatus = Self.describeSpeech(status)
                if downloadSpeech, status != .installed {
                    self.speechStatus = "准备日语资源中…"
                    try await SpeechResources.prepare(module)
                    guard self.resourceID == id else { return }
                    self.speechStatus = "已安装"
                }
            } catch {
                guard self.resourceID == id else { return }
                self.speechStatus = "不可用：\(error.localizedDescription)"
            }
            let status = await AppleTranslation.status()
            guard self.resourceID == id else { return }
            self.translationStatus = Self.describeTranslation(status)
        }
    }
    private static func permissionDescription() -> String {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return "已授权"
        case .denied: return "已拒绝：请到系统设置恢复"
        case .undetermined: return "尚未申请"
        @unknown default: return "未知"
        }
    }
    private static func describeSpeech(_ status: AssetInventory.Status) -> String {
        switch status {
        case .installed: return "已安装"
        case .supported: return "支持，待下载"
        case .downloading: return "系统下载中"
        case .unsupported: return "不支持"
        @unknown default: return "未知状态"
        }
    }
    private static func describeTranslation(_ status: LanguageAvailability.Status) -> String {
        switch status {
        case .installed: return "已安装"
        case .supported: return "支持，待下载"
        case .unsupported: return "不支持 ja → zh-Hans"
        @unknown default: return "未知状态"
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
        translationError = nil
        translationStatus = "检查语言资源，等待系统确认…"
        return id
    }
    private func finishTranslationPreparation(_ id: UUID, result: Result<LanguageAvailability.Status, Error>) {
        guard translationPrepID == id else { return }
        guard !Task.isCancelled else { cancelTranslationPreparation(); return }
        translationPrepID = nil
        preparingTranslation = false
        switch result {
        case .success(let status):
            translationStatus = Self.describeTranslation(status)
            if status == .unsupported { translationError = "当前设备不支持 ja → zh-Hans。保留日语字幕。" }
            else if status != .installed { translationError = "资源仍未就绪。联网后重新准备。" }
        case .failure(let error):
            translationStatus = "准备未完成"
            translationError = "准备失败：\(error.localizedDescription)。可重新准备。"
        }
    }
    func cancelTranslationPreparation() {
        guard translationPrepID != nil else { return }
        translationPrepID = nil
        preparingTranslation = false
        translationStatus = "准备已取消，请重新检查"
    }
    func start() {
        guard mode != .demo, authorized, !busy else { return }
        stopTextWork(); transcript.clear(); replyPin.clear(); replies = []; replySource = "固定句库"
        meetingStartedAt = nil; stoppedDuration = 0; meetingID = UUID()
        audio = AudioSnapshot(); translationLatency = LatencyWindow(); translationWait = LatencyWindow()
        translationMS = nil; generationMS = nil
        errorMessage = nil; translationError = nil; generationError = nil
        let id = UUID(); runID = id; phase = .preparing
        let chosenMode = mode, chosenKind = kind, fast = fastCaptions
        if chosenMode == .live { _ = transcript.begin(id) }
        startTask = Task { [weak self] in
            guard let self else { return }
            do {
                var format: AVAudioFormat?
                var module: SpeechTranscriber?
                // Do not download implicitly while capturing. Resource preparation is explicit.
                if chosenMode == .live {
                    let speech = try await SpeechResources.module(fast: fast)
                    let status = await AssetInventory.status(forModules: [speech])
                    guard self.runID == id else { return }
                    self.speechStatus = Self.describeSpeech(status)
                    guard status == .installed else { throw AppFailure("日语识别资源未就绪。停止后点「准备日语资源」，联网下载再重试。") }
                    guard let compatible = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [speech]) else { throw AppFailure("没有兼容的识别音频格式。") }
                    guard self.runID == id else { return }
                    module = speech; format = compatible
                    let translationState = await AppleTranslation.status()
                    guard self.runID == id else { return }
                    self.translationStatus = Self.describeTranslation(translationState)
                    self.modelStatus = AppleReplies.status
                }
                // Permission is requested only for the explicit capture action, not demo or resource checks.
                let granted = await AVAudioApplication.requestRecordPermission()
                guard self.runID == id else { return }
                self.permissionStatus = Self.permissionDescription()
                guard granted else { throw AppFailure("麦克风权限被拒绝。打开系统设置 → KikuMeet 会议助手 → 麦克风，授权后重试。") }
                try Task.checkCancellation()
                if let module, let format {
                    let localAnalyzer = SpeechAnalyzer(modules: [module]); self.analyzer = localAnalyzer
                    let (stream, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(64))
                    self.inputs = input
                    try await localAnalyzer.prepareToAnalyze(in: format)
                    guard self.runID == id, !Task.isCancelled else { await localAnalyzer.cancelAndFinishNow(); return }
                    self.resultTask = Task { [weak self] in
                        do {
                            for try await result in module.results {
                                guard !Task.isCancelled, let self, self.runID == id else { return }
                                guard self.capture.isAccepting else { continue }
                                let start = CMTimeGetSeconds(result.range.start)
                                let end = CMTimeGetSeconds(CMTimeRangeGetEnd(result.range))
                                guard start.isFinite, end.isFinite, start >= 0, end > start, end < 86400 * 7 else { continue }
                                let event = RecognitionEvent(session: id, span: .init(start: Int64((start*1_000_000).rounded()), end: Int64((end*1_000_000).rounded())), text: String(result.text.characters), final: result.isFinal)
                                self.receive(event)
                            }
                            if let self, self.runID == id, !Task.isCancelled { self.stop(reason: "识别结果流提前结束。请重新开始。") }
                        } catch {
                            if let self, self.runID == id, !Task.isCancelled { self.stop(reason: "识别失败：\(error.localizedDescription)") }
                        }
                    }
                    try await localAnalyzer.start(inputSequence: stream)
                    guard self.runID == id, !Task.isCancelled else { await localAnalyzer.cancelAndFinishNow(); return }
                }
                guard self.runID == id, !Task.isCancelled else { return }
                self.audio = try self.capture.start(kind: chosenKind, target: format, input: self.inputs, onMetrics: { [weak self] metrics in
                    guard let self, self.runID == id, self.capture.isAccepting else { return }
                    self.audio.metrics = metrics
                }, onFailure: { [weak self] reason in
                    guard let self, self.runID == id else { return }
                    self.stop(reason: reason)
                })
                self.captureStart = ProcessInfo.processInfo.systemUptime
                if chosenMode == .live { self.meetingStartedAt = Date() }
                self.phase = .running
                self.startTask = nil
            } catch {
                guard self.runID == id else { return }
                self.stop(reason: error.localizedDescription)
            }
        }
    }
    private func receive(_ event: RecognitionEvent) {
        guard runID == event.session, phase == .running, capture.isAccepting else { return }
        let before = transcript.segments.last.map { ($0.id, $0.revision) }
        let elapsed = captureStart.map { ProcessInfo.processInfo.systemUptime - $0 }
        // Provisional translation has its own revision token and never writes a final row.
        let token = transcript.accept(event, elapsed: elapsed)
        if let token {
            replyPin.reconcile(transcript.segments)
            cancelRetiredTranslations()
            translate(token)
            if let latest = transcript.segments.last, before?.0 != latest.id || before?.1 != latest.revision {
                updateReplies(latest)
            }
        }
        syncPreview()
    }
    private func cancelPreview() {
        previewTranslation.clear()
        // Keep the task handle until its actual exit; a cancelled system request may still finish.
        previewTask?.cancel()
    }
    private func syncPreview() {
        guard quickChinese, phase == .running, capture.isAccepting,
              translationStatus == "已安装", let id = runID,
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
              translationStatus == "已安装", translationWork.isEmpty, previewTask == nil,
              let token = previewTranslation.token, token.session == runID,
              !previewTranslation.attempted else { return }
        previewTask = Task { [weak self] in
            guard let self else { return }
            defer { self.previewTask = nil; self.schedulePreviewIfIdle() }
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled, self.phase == .running, self.capture.isAccepting,
                      self.runID == token.session, self.translationWork.isEmpty,
                      self.previewTranslation.begin(token) else { return }
                let output = try await self.translator.translate(token.japanese)
                guard !Task.isCancelled, self.phase == .running, self.capture.isAccepting,
                      self.runID == token.session else { return }
                self.previewTranslation.complete(token, chinese: output)
            } catch {
                // A speculative failure never marks a stable translation as failed.
            }
        }
    }
    private func cancelRetiredTranslations() {
        let snapshot = transcript
        translationWork.discardPending(keeping: { snapshot.matches($0) })
        for key in Array(enqueuedAt.keys) where !snapshot.matches(key) { enqueuedAt.removeValue(forKey: key) }
        for (key, task) in translations where !snapshot.matches(key) {
            // Keep the slot occupied until SDK cancellation actually completes.
            task.cancel()
        }
    }
    private func translate(_ token: WorkToken) {
        guard transcript.row(for: token) != nil, translationWork.enqueue(token) else { return }
        enqueuedAt[token] = ProcessInfo.processInfo.systemUptime
        cancelPreview()
        drainFinalTranslations()
    }
    private func drainFinalTranslations() {
        guard phase != .preparing, phase != .stopping,
              phase != .running || capture.isAccepting else { return }
        while let token = translationWork.next() {
            guard let row = transcript.row(for: token) else {
                translationWork.finish(token); enqueuedAt.removeValue(forKey: token); continue
            }
            let text = row.japanese
            let queuedAt = enqueuedAt.removeValue(forKey: token) ?? ProcessInfo.processInfo.systemUptime
            translations[token] = Task { [weak self] in
                guard let self else { return }
                defer {
                    self.translations.removeValue(forKey: token)
                    self.translationWork.finish(token)
                    self.drainFinalTranslations()
                    self.syncPreview()
                }
                guard !Task.isCancelled, self.transcript.matches(token),
                      self.phase != .running || self.capture.isAccepting else { return }
                let started = ProcessInfo.processInfo.systemUptime
                self.translationWait.add(max(0, started - queuedAt) * 1000)
                do {
                    let translated = try await self.translator.translate(text)
                    guard !Task.isCancelled, (self.phase != .running || self.capture.isAccepting),
                          self.transcript.complete(token, .translated(translated)) else { return }
                    let ms = (ProcessInfo.processInfo.systemUptime - started) * 1000
                    self.translationMS = ms
                    self.translationLatency.add(ms)
                    self.translationStatus = "已安装"; self.translationError = nil
                } catch {
                    guard !Task.isCancelled, (self.phase != .running || self.capture.isAccepting),
                          self.transcript.complete(token, .failed(error.localizedDescription)) else { return }
                    self.translationMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
                    self.translationError = error.localizedDescription
                }
            }
        }
    }
    func retry(_ row: Segment) {
        guard mode == .live, phase != .preparing, phase != .stopping, !preparingTranslation, !checkingResources else { return }
        if phase == .idle { transcript.resumeTextWork() }
        if let token = transcript.retry(row.id) { cancelRetiredTranslations(); translate(token) }
    }
    private func updateReplies(_ row: Segment) {
        generationTask?.cancel(); generationTask = nil; generationError = nil; generationMS = nil
        replies = ReplyPolicy.fallback(for: row.japanese); replySource = "固定句库"
        guard !replies.isEmpty, useModel, let token = transcript.token(for: row) else { return }
        modelStatus = AppleReplies.status
        guard modelStatus.hasPrefix("可用") else { return }
        let previous = transcript.segments.dropLast().suffix(3).map(\.japanese)
        let text = row.japanese
        generationTask = Task { [weak self] in
            guard let self else { return }
            self.modelStatus = AppleReplies.status
            let started = ProcessInfo.processInfo.systemUptime
            do {
                let output = try await AppleReplies.generate(question: text, previous: previous)
                guard !Task.isCancelled, self.capture.isAccepting, self.transcript.matches(token), self.transcript.segments.last?.id == token.segment else { return }
                self.generationMS = (ProcessInfo.processInfo.systemUptime-started)*1000
                guard let accepted = ReplyPolicy.validated(output, for: text) else { self.generationError = "模型输出未通过校验，保留固定句库。"; return }
                self.replies = accepted; self.replySource = "设备模型选句（已校验）"
            } catch {
                guard !Task.isCancelled, self.capture.isAccepting, self.transcript.matches(token), self.transcript.segments.last?.id == token.segment else { return }
                self.generationMS = (ProcessInfo.processInfo.systemUptime-started)*1000
                self.generationError = "模型不可用或失败，固定句库仍可用：\(error.localizedDescription)"
            }
        }
    }
    private func stopTextWork() {
        cancelPreview()
        transcript.stop()
        translationWork.clearPending(); enqueuedAt.removeAll()
        for task in translations.values { task.cancel() }
        generationTask?.cancel(); generationTask = nil
    }
    func stop(reason: String? = nil) {
        if let reason { errorMessage = reason }
        stoppedDuration = elapsed
        runID = nil; captureStart = nil; authorized = false
        if checkingResources { resourceID = nil; resourceTask?.cancel(); resourceTask = nil; checkingResources = false; speechStatus = "检查／准备已取消，请重新检查" }
        cancelTranslationPreparation()
        // Close the audio gate first and invalidate every recognition / translation token.
        capture.stop(); stopTextWork() // Keep the last scalar input report for diagnostics.
        startTask?.cancel(); startTask = nil; resultTask?.cancel(); resultTask = nil
        inputs?.finish(); inputs = nil
        if let old = analyzer {
            analyzer = nil; phase = .stopping
            cleanupTask = Task { [weak self] in
                await old.cancelAndFinishNow()
                guard let self, self.phase == .stopping else { return }
                self.phase = .idle; self.cleanupTask = nil
            }
        } else if phase != .stopping { phase = .idle }
    }
    func clear() {
        stop(); transcript.clear(); replyPin.clear(); replies = []; replySource = "固定句库"
        meetingStartedAt = nil; stoppedDuration = 0; meetingID = UUID()
        audio = AudioSnapshot(); translationLatency = LatencyWindow(); translationWait = LatencyWindow()
        translationMS = nil; generationMS = nil; translationError = nil; generationError = nil
    }
    func background() {
        if phase != .idle || !translationWork.isEmpty { stop(reason: "应用进入后台，已停止。请手动重新开始。") }
        resourceID = nil; resourceTask?.cancel(); resourceTask = nil; checkingResources = false
        cancelTranslationPreparation()
        authorized = false
    }
}
