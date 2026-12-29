import Foundation
import Combine

// A manual confirmation is valid only for the question, fields and destination shown.
struct AnswerPreview: Identifiable {
    let id = UUID()
    let question: MeetingQuestion
    let request: ExpressionRequest
    let endpoint: String
    let serviceRevision: UUID
    let approvalRevision: UUID
    let speed: ExpressionSpeed
    let retry: Bool
}

// Meeting-local information never belongs in ExpressionLog, diagnostics or UserDefaults.
@MainActor final class MeetingAssistant: ObservableObject {
    @Published private(set) var preparation = MeetingPreparation()
    @Published private(set) var permission = MeetingPermission()
    @Published private(set) var report: ReportDraft?
    @Published private(set) var reportMessage: String?
    @Published private(set) var reporting = false
    @Published private(set) var live = false
    @Published private(set) var question: MeetingQuestion?
    @Published private(set) var pinned = false
    @Published private(set) var answer: String?
    @Published private(set) var answerMessage: String?
    @Published private(set) var answering = false
    @Published var stance: AnswerStance = .recommended {
        didSet { if stance != oldValue { invalidateAnswer() } }
    }
    @Published var supplement = "" {
        didSet { if supplement != oldValue { invalidateAnswer() } }
    }
    @Published var count: Int {
        didSet {
            guard oldValue != count else { return }
            defaults.set(count, forKey: "meeting.count")
            setCaptions(false)
        }
    }
    @Published var preference: String {
        didSet { defaults.set(preference, forKey: "meeting.preference"); invalidateAnswer() }
    }
    @Published var useBuiltIns: Bool {
        didSet { defaults.set(useBuiltIns, forKey: "meeting.builtIns"); invalidateAnswer() }
    }
    private let defaults: UserDefaults
    private let services: ExpressionServices
    private var reportTask: Task<Void,Never>?
    private var answerTask: Task<Void,Never>?
    private var approvalRevision = UUID()
    private var answerCaptions: [String]?
    private var lastDetected: MeetingQuestion?
    private weak var automaticWriter: ExpressionModel?
    private var authorizedRevision: UUID?
    private var cache: [(ExpressionRequest, ExpressionSpeed, UUID, String)] = []

    init(services: ExpressionServices = ExpressionServices(), defaults: UserDefaults = .standard) {
        self.services = services
        self.defaults = defaults
        let n = defaults.integer(forKey: "meeting.count")
        count = GenerationContext.validCount(n)
        preference = defaults.string(forKey: "meeting.preference") ?? ""
        useBuiltIns = defaults.bool(forKey: "meeting.builtIns")
    }

    func save(_ draft: MeetingPreparation, useBackground: Bool) {
        guard draft.valid else { return }
        if preparation != draft {
            cancelReport()
            preparation = draft
            report = nil
            reportMessage = nil
        }
        cache.removeAll()
        permission.background = useBackground && !draft.fields.isEmpty
        invalidateAnswer()
    }
    func began() {
        cancelReport()
        resetQuestion()
        lastDetected = nil
        live = true
    }
    func stopped() {
        guard live else { return } // Failed opening must keep the next meeting's draft.
        live = false
        revoke()
        preparation = MeetingPreparation()
        report = nil
        reportMessage = nil
        supplement = ""
    }
    func clear() {
        live = false
        revoke()
        save(MeetingPreparation(), useBackground: false)
        lastDetected = nil
        resetQuestion()
    }
    func revoke(keepingAnswer: Bool = false) {
        approvalRevision = UUID()
        permission = MeetingPermission()
        automaticWriter = nil
        authorizedRevision = nil
        cache.removeAll()
        cancelReport()
        if keepingAnswer { cancelAnswer() } else { invalidateAnswer() }
    }
    func setCaptions(_ value: Bool) {
        permission.captions = live && value
        cache.removeAll()
        invalidateAnswer()
    }
    func setAutomatic(_ value: Bool, writer: ExpressionModel) {
        permission.automatic = value && live && writer.config.enabled
        automaticWriter = permission.automatic ? writer : nil
        authorizedRevision = permission.automatic ? writer.serviceRevision : nil
        cancelAnswer()
    }
    private func context(_ text: String, rows: ArraySlice<Segment>,
                         grants: MeetingPermission, source: MeetingPreparation) -> GenerationContext {
        let entries = ITGlossary.decode(defaults.data(forKey: "v022.customGlossary") ?? Data())
        return .make(input: text, preparation: source, grants: grants, recent: rows, count: count,
                     custom: entries, builtIns: useBuiltIns, preferences: preference)
    }
    func expressionContext(_ input: String, transcript: Transcript) -> GenerationContext {
        context(input, rows: transcript.segments[...], grants: live ? permission : MeetingPermission(), source: preparation)
    }

    // A one-off report never includes captions. Only an explicit rewrite includes the prior report.
    func reportRequest(style: SpeechStyle, rephrase: Bool) -> ExpressionRequest {
        let intro = MeetingPreparation(kind: preparation.kind, background: preparation.progress.isEmpty ? "" : preparation.background)
        let context = self.context(preparation.topics.map(\.value).joined(separator: "\n"), rows: [],
                                   grants: MeetingPermission(background: true), source: intro)
        return ExpressionRequest(input: preparation.topics.map(\.source).joined(separator: "\n"),
                                 style: style, previous: rephrase ? report?.text : nil, edit: rephrase ? .rephrase : nil,
                                 purpose: .report(preparation.topics.count), context: context)
    }

    func cancelReport() {
        reportTask?.cancel()
        reportTask = nil
        reporting = false
    }
    @discardableResult
    func generateReport(writer: ExpressionModel, rephrase: Bool = false) -> Task<Void,Never>? {
        guard !reporting, !preparation.topics.isEmpty, preparation.valid else { return nil }
        if rephrase && (!writer.config.enabled || report == nil) { return nil }
        let revision = writer.serviceRevision
        let request = reportRequest(style: writer.style, rephrase: rephrase)
        let topics = preparation.topics, settings = writer.config, speed = writer.speed, service = services
        reportMessage = nil
        reporting = true
        let job = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.reporting = false; self?.reportTask = nil }
            }
            do {
                guard writer.serviceRevision == revision else { return }
                var warning: String?
                if settings.enabled {
                    do {
                        try Task.checkCancellation()
                        let output = try await service.limited(request, config: settings, speed: speed)
                        let result = try ReportDraft(topics: topics, output: output, local: false)
                        try Task.checkCancellation()
                        guard writer.serviceRevision == revision else { return }
                        self?.report = result
                        return
                    } catch {
                        guard !rephrase, settings.fallback, (error as? ExpressionFailure) != .clarify else { throw error }
                        guard writer.serviceRevision == revision else { return }
                        warning = (error as? ExpressionFailure ?? .network).localizedDescription
                    }
                }
                var parts = [String]()
                for topic in topics {
                    try Task.checkCancellation()
                    let line = try await service.translate(topic.source)
                    try Task.checkCancellation()
                    parts.append(line.components(separatedBy: .newlines).joined(separator: " "))
                }
                let local = try ReportDraft(topics: topics, output: parts.joined(separator: "\n"), local: true)
                guard writer.serviceRevision == revision else { return }
                self?.report = local
                self?.reportMessage = (warning ?? "") + "使用本地逐项翻译，请核对表达。"
            } catch {
                guard !Task.isCancelled, writer.serviceRevision == revision else { return }
                self?.reportMessage = (error as? ExpressionFailure ?? .resource).localizedDescription
                    + (self?.report == nil ? "" : "保留上一版汇报。")
            }
        }
        reportTask = job
        return job
    }

    func cancelAnswer() {
        answerTask?.cancel()
        answerTask = nil
        answering = false
    }
    func invalidateAnswer() {
        approvalRevision = UUID()
        answerCaptions = nil
        cancelAnswer()
        answer = nil
        answerMessage = nil
    }
    private func resetQuestion() {
        invalidateAnswer()
        question = nil
        pinned = false
        stance = .recommended
        supplement = ""
        cache.removeAll()
    }
    func select(_ row: Segment) {
        if question?.matches(row) == true { pinned = true; return }
        resetQuestion()
        question = MeetingQuestion(row)
        pinned = true
    }
    func togglePin() {
        guard question != nil else { return }
        if pinned {
            if lastDetected == question {
                pinned = false
                return
            }
            let latest = lastDetected
            resetQuestion()
            question = latest
        } else { pinned = true }
    }

    // Called only after an accepted final, never after a translation update or provisional text.
    func received(_ transcript: Transcript, allowAutomatic: Bool = true) {
        guard live else { return }
        let lostSelection = question.map { !$0.matches(transcript.row(id: $0.id)) } ?? false
        let lostPin = pinned && lostSelection
        if lostSelection { resetQuestion() }
        if let question, let answerCaptions, let prior = transcript.rows(before: question.id),
           !prior.suffix(GenerationContext.validCount(count)).elementsEqual(answerCaptions, by: { $0.japanese == $1 }) {
            invalidateAnswer()
            answerMessage = "引用的定稿已更新，请重新生成。"
        }
        if let lastDetected, !lastDetected.matches(transcript.row(id: lastDetected.id)) { self.lastDetected = nil }
        guard let row = transcript.segments.last, ReplyPolicy.classify(row.japanese) != .statement else { return }
        let latest = MeetingQuestion(row)
        guard latest != lastDetected else {
            if lostSelection { question = latest }
            return
        }
        lastDetected = latest
        guard !pinned else { return }
        resetQuestion()
        question = latest
        if !lostPin, allowAutomatic, permission.automatic, let writer = automaticWriter, writer.serviceRevision == authorizedRevision {
            generateAnswer(writer: writer, transcript: transcript)
        }
    }
    func answerRequest(style: SpeechStyle, transcript: Transcript) -> ExpressionRequest? {
        guard let question, question.matches(transcript.row(id: question.id)), supplement.count <= 300 else { return nil }
        guard let rows = transcript.rows(before: question.id) else { return nil }
        let info = context(question.text + "\n" + supplement, rows: rows,
                           grants: live ? permission : MeetingPermission(), source: preparation)
        return ExpressionRequest(input: supplement, style: style, previous: nil, edit: nil,
                                 purpose: .answer(stance, question.text), context: info)
    }

    func previewAnswer(writer: ExpressionModel, transcript: Transcript) -> AnswerPreview? {
        guard writer.config.enabled, !answering, let question,
              let request = answerRequest(style: writer.style, transcript: transcript) else { return nil }
        pinned = true
        return AnswerPreview(question: question, request: request, endpoint: writer.config.endpoint,
                             serviceRevision: writer.serviceRevision, approvalRevision: approvalRevision,
                             speed: writer.speed, retry: answer != nil)
    }

    @discardableResult
    func generateAnswer(writer: ExpressionModel, transcript: Transcript,
                        confirming preview: AnswerPreview? = nil) -> Task<Void,Never>? {
        guard !answering, let question, let request = answerRequest(style: writer.style, transcript: transcript) else { return nil }
        if let preview {
            guard pinned, preview.question == question, preview.request == request,
                  preview.serviceRevision == writer.serviceRevision, preview.speed == writer.speed,
                  preview.approvalRevision == approvalRevision, writer.config.enabled else {
                answerMessage = "问题、上下文或授权已变化，未发送。请重新预览。"
                return nil
            }
        }
        let settings = writer.config, speed = writer.speed, revision = writer.serviceRevision, service = services
        let fallback = ReplyPolicy.fallback(for: question.text).first { $0.kind == stance.local }
        let safe = fallback?.japanese ?? "現時点では、まだ確認が必要です。"
        invalidateAnswer()
        if settings.enabled && permission.captions { answerCaptions = request.context.captions }
        if preview?.retry != true, let hit = cache.first(where: { $0.0 == request && $0.1 == speed && $0.2 == revision }) {
            answer = hit.3
            answerMessage = "已复用本场回答"
            return nil
        }
        guard settings.enabled else {
            answer = safe
            answerMessage = "本地固定话术，未使用补充信息。"
            return nil
        }
        answering = true
        let job = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.answering = false; self?.answerTask = nil }
            }
            do {
                try Task.checkCancellation()
                guard writer.serviceRevision == revision else { return }
                let output = try await service.limited(request, config: settings, speed: speed)
                guard !Task.isCancelled, let self, self.question == question,
                      writer.serviceRevision == revision else { return }
                self.cache.removeAll { $0.0 == request && $0.1 == speed && $0.2 == revision }
                self.cache.insert((request, speed, revision, output), at: 0)
                self.cache = Array(self.cache.prefix(8))
                self.answer = output
                self.answerMessage = "AI 建议 · 请核实后照读"
            } catch {
                guard !Task.isCancelled, writer.serviceRevision == revision else { return }
                let failure = error as? ExpressionFailure ?? .network
                self?.answerMessage = failure.localizedDescription
                if settings.fallback, failure != .clarify {
                    self?.answer = safe
                    self?.answerMessage = failure.localizedDescription + "本地固定话术，未使用补充信息。"
                }
            }
        }
        answerTask = job
        return job
    }
}
