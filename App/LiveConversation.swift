import Foundation
import Combine

/// One local draft and one independent editing state per referenced caption.
/// The shared service configuration never grants permission to send a meeting.
@MainActor final class LiveConversation: ObservableObject {
    struct Page {
        var question: LockedQuestion?
        var draft = ""
        var options: [ReplyOption] = []
        var selected: ReplyOption?
        var showingOptions = false
        var result: ExpressionRecord?
    }

    @Published private(set) var page = Page()
    @Published private(set) var history: [ExpressionRecord] = []
    @Published private(set) var enabled = false
    @Published private(set) var speechAllowed = false
    @Published private(set) var captionsAllowed = false
    @Published private(set) var note: String?
    @Published private(set) var working = false
    @Published private(set) var backError = false
    @Published var browsing = false
    @Published var expanded = false

    private var ordinary = Page()
    private var drafts: [UUID: String] = [:]
    private var requestID: UUID?
    private var job: Task<Void, Never>?
    private var backJob: Task<Void, Never>?
    private let services: ExpressionServices

    init(services: ExpressionServices) { self.services = services }

    // The editor binds via the observed object's key path. Draft mutations and
    // cancellation of invalidated requests must happen synchronously on MainActor.
    var draft: String {
        get { page.draft }
        set { edit(newValue) }
    }
    var input: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var answering: Bool { page.question != nil }
    var canSend: Bool { enabled && input.count <= 300 && (answering || !input.isEmpty) }

    var cancelEnhancements: (() -> Void)?

    func setGrants(speech: Bool, captions: Bool) {
        if speechAllowed && !speech { cancel(); backTranslateIfNeeded() }
        if !captions { cancelEnhancements?() }
        speechAllowed = speech
        captionsAllowed = captions
    }

    func reset() {
        suspend(revoke: true)
        page = Page()
        ordinary = Page()
        drafts.removeAll()
        history.removeAll()
        expanded = false
        browsing = false
    }

    func resume() {
        enabled = true
        backTranslateIfNeeded()
    }

    func suspend(revoke: Bool) {
        enabled = false
        cancelEnhancements?()
        cancel()
        if revoke { setGrants(speech: false, captions: false) }
    }

    func cancel() {
        job?.cancel()
        job = nil
        requestID = nil
        backJob?.cancel()
        backJob = nil
        working = false
        note = nil
        backError = false
    }

    func edit(_ text: String) {
        guard page.draft != text else { return }
        cancel()
        page.draft = text
        page.options = []
        page.selected = nil
        page.showingOptions = false
        if page.result?.input != input { page.result = nil }
        else { backTranslateIfNeeded() }
    }

    func quote(_ row: Segment, in transcript: Transcript) {
        guard enabled, transcript.row(id: row.id)?.revision == row.revision else { return }
        let question = LockedQuestion(row, in: transcript)
        browsing = false
        if page.question == question { return }
        cancel()
        if let old = page.question { drafts[old.id] = page.draft }
        else { ordinary = page }
        page = Page(question: question, draft: drafts[row.id] ?? "")
    }

    func reconcile(_ transcript: Transcript) {
        guard let old = page.question else { return }
        if let row = transcript.row(id: old.id) {
            if LockedQuestion(row, in: transcript) != old {
                cancel()
                page = Page(question: LockedQuestion(row, in: transcript), draft: page.draft)
                note = "引用内容已更新，请核对后重新生成。"
            }
        } else {
            closeQuestion()
            note = "引用的字幕已被修订，请重新选择。"
        }
    }

    func closeQuestion() {
        guard let question = page.question else { return }
        cancel()
        drafts[question.id] = page.draft
        page = ordinary
        ordinary = Page()
        browsing = false
        backTranslateIfNeeded()
    }

    func showOptions() {
        guard !page.options.isEmpty else { return }
        cancel()
        page.showingOptions = true
    }

    func select(_ option: ReplyOption) {
        guard enabled, page.options.contains(option), page.showingOptions else { return }
        cancel()
        page.selected = option
        page.showingOptions = false
        use(text: option.ja, source: option.zh, local: false, translation: option.zh)
    }

    func restore(_ item: ExpressionRecord) {
        cancel()
        if answering { closeQuestion(); cancel() }
        page = Page(draft: item.input, result: item)
        browsing = false
        backTranslateIfNeeded()
    }

    private func use(text: String, source: String, local: Bool, translation: String? = nil) {
        let version = ExpressionVersion(text: text, local: local, seconds: 0, translation: translation)
        let record = ExpressionRecord(input: source, versions: [version], index: 0)
        page.result = record
        history.removeAll { $0.version.text == text && $0.input == source }
        history.insert(record, at: 0)
        backTranslateIfNeeded()
    }

    func backTranslateIfNeeded() {
        guard enabled, let record = page.result, record.version.translation == nil else { return }
        backJob?.cancel()
        backError = false
        backJob = Task { [weak self, services] in
            let output = try? await services.backTranslate(record.version.text)
            guard let self, !Task.isCancelled, self.page.result?.id == record.id else { return }
            guard let output, !output.isEmpty else { self.backError = true; return }
            var updated = record
            updated.versions[0].translation = output
            self.page.result = updated
            if let index = self.history.firstIndex(where: { $0.id == record.id }) {
                self.history[index] = updated
            }
        }
    }

    @discardableResult
    func generate(config: ExpressionConfig, speed: ExpressionSpeed, custom: [GlossaryEntry],
                  rewrite: Bool = false) -> Task<Void, Never>? {
        guard enabled, !working else { return nil }
        let question = page.question
        let previous = rewrite ? page.result?.version.text : nil
        let source = rewrite ? page.result?.input ?? input : input
        let action = LiveAction.decide(answering: answering, input: source,
                                       online: speechAllowed && config.enabled)
        guard action != .disabled else { return nil }
        cancel()
        guard action != .enterText else {
            note = "AI 未开启，请输入自己的想法后使用本地翻译。"
            return nil
        }
        let context = LiveRequest.context(input: source + "\n" + (question?.text ?? ""),
                                          prior: question?.prior ?? [], custom: custom)
        let id = UUID()
        requestID = id
        working = true
        job = Task { [weak self, services] in
            guard !Task.isCancelled, self?.requestID == id else { return }
            defer {
                if self?.requestID == id {
                    self?.working = false
                    self?.job = nil
                    self?.requestID = nil
                }
            }
            do {
                if action == .choices, let question {
                    let request = LiveRequest(purpose: .choices, text: question.text, context: context)
                    let raw = try await services.live(request, config, speed)
                    let list = try LiveRequest.options(raw)
                    guard self?.requestID == id, !Task.isCancelled else { return }
                    self?.page.options = list
                    self?.page.selected = nil
                    self?.page.result = nil
                    self?.page.showingOptions = true
                    return
                }
                if action == .single {
                    let request = ExpressionRequest(input: source, style: .natural, previous: previous,
                        edit: rewrite ? .rephrase : nil, purpose: question.map { .directAnswer($0.text) } ?? .expression,
                        context: context)
                    let japanese = try await services.limited(request, config: config, speed: speed)
                    guard self?.requestID == id, !Task.isCancelled else { return }
                    self?.page.showingOptions = false
                    self?.use(text: japanese, source: source, local: false)
                    return
                }
            } catch {
                guard self?.requestID == id, !Task.isCancelled else { return }
                if action == .choices {
                    self?.note = "未能获取三个完整回答，请重试或输入自己的想法。"
                    return
                }
                self?.note = "AI 暂不可用，已切换到本地翻译。"
            }
            guard !source.isEmpty, self?.requestID == id, !Task.isCancelled else { return }
            do {
                let output = try await services.translate(source)
                guard !output.isEmpty else { throw ExpressionFailure.resource }
                guard self?.requestID == id, !Task.isCancelled else { return }
                self?.page.showingOptions = false
                self?.use(text: output, source: source, local: true)
            } catch {
                if self?.requestID == id && !Task.isCancelled { self?.note = ExpressionFailure.resource.localizedDescription }
            }
        }
        return job
    }
}
