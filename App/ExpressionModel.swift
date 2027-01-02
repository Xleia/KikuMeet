import Foundation
import Combine
import Translation

struct ExpressionServices: Sendable {
    var generate: @Sendable (ExpressionRequest, ExpressionConfig, ExpressionSpeed) async throws -> String = { request, config, speed in
        let key = try RelayKey.read(for: RelayAddress(config.endpoint))
        return try await RelayClient.shared.generate(request, config: config, speed: speed, key: key).0
    }
    var translate: @Sendable (String) async throws -> String = { input in
        let from = AppleTranslation.target, to = AppleTranslation.source
        return try await AppleTranslation.withLocalRetry {
            let session = TranslationSession(installedSource: from, target: to)
            return try await session.translate(input).targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    var backTranslate: @Sendable (String) async throws -> String = { try await AppleTranslation().translate($0) }

    var live: @Sendable (LiveRequest, ExpressionConfig, ExpressionSpeed) async throws -> String = {
        try await RelayClient.shared.live($0, config: $1, speed: $2)
    }
    var identifyQuestions: @Sendable (QuoteAnalysis, [String]) async throws -> String = {
        try await AppleReplies.identifyQuestions($0, prior: $1)
    }

    func limited(_ request: ExpressionRequest, config: ExpressionConfig, speed: ExpressionSpeed) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                try Task.checkCancellation()
                return try await generate(request, config, speed)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(max(1, min(config.timeout, 60))))
                throw ExpressionFailure.timeout
            }
            guard let output = try await group.next() else { throw CancellationError() }
            return output
        }
    }
}

@MainActor final class ExpressionModel: ObservableObject {
    private let services: ExpressionServices
    private let defaults: UserDefaults
    private let onServiceChange: @MainActor () -> Void
    @Published private(set) var serviceRevision = UUID()
    @Published private(set) var config: ExpressionConfig
    @Published private(set) var favorites: [ExpressionRecord]
    @Published private(set) var log = ExpressionLog()
    @Published var draft = "" { didSet { if draft != oldValue { cancel() } } }
    @Published var style: SpeechStyle {
        didSet { cancel(); defaults.set(style.rawValue, forKey: "expression.style") }
    }
    @Published var speed: ExpressionSpeed {
        didSet { cancel(); defaults.set(speed.rawValue, forKey: "expression.speed") }
    }
    @Published private(set) var failed = false
    @Published private(set) var working = false
    @Published private(set) var translating = false
    @Published private(set) var note: String?
    @Published private(set) var backError: String?
    private var task: Task<Void,Never>?
    private var backTask: Task<Void,Never>?
    private var token: UUID?
    private var backToken: UUID?
    var current: ExpressionRecord? { log.current }
    var input: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSubmit: Bool { !working && (1...300).contains(input.count) }
    var hasWork: Bool { !log.history.isEmpty || !input.isEmpty }
    var showOld: Bool { current != nil && (working || failed || current?.input != input) }

    init(services: ExpressionServices = ExpressionServices(), defaults: UserDefaults = .standard,
         onServiceChange: @escaping @MainActor () -> Void = {}) {
        self.onServiceChange = onServiceChange
        self.services = services
        self.defaults = defaults
        let decoder = JSONDecoder()
        config = (try? decoder.decode(ExpressionConfig.self, from: defaults.data(forKey: "expression.config") ?? Data())) ?? ExpressionConfig()
        favorites = (try? decoder.decode([ExpressionRecord].self, from: defaults.data(forKey: "expression.saved") ?? Data()))?.filter {
            $0.versions.indices.contains($0.index)
        } ?? []
        style = SpeechStyle(rawValue: defaults.string(forKey: "expression.style") ?? "") ?? .natural
        speed = ExpressionSpeed(rawValue: defaults.string(forKey: "expression.speed") ?? "") ?? .balanced
    }

    func apply(_ value: ExpressionConfig) {
        cancel()
        onServiceChange()
        config = value
        serviceRevision = UUID()
        defaults.set(try? JSONEncoder().encode(value), forKey: "expression.config")
    }
    func cancel() {
        token = nil
        failed = false
        task?.cancel()
        task = nil
        working = false
        note = nil
    }
    private func stopBack() {
        backToken = nil
        backTask?.cancel()
        backTask = nil
        translating = false
        backError = nil
    }
    func suspend() { cancel(); stopBack() }
    func reset() { suspend(); log = ExpressionLog(); draft = "" }

    @discardableResult
    func submit(_ edit: ExpressionEdit? = nil, context: GenerationContext = GenerationContext()) -> Task<Void,Never>? {
        guard canSubmit else { return nil }
        if edit != nil && (current?.input != input || !config.enabled) { return nil }
        let request = ExpressionRequest(input: input, style: style,
                                        previous: edit == nil ? nil : current?.version.text, edit: edit, context: context)
        let id = UUID(), start = ProcessInfo.processInfo.systemUptime
        token = id
        failed = false
        working = true
        note = nil
        let service = services, settings = config, tier = speed
        let job = Task { [weak self] in
            guard !Task.isCancelled, self?.token == id else { return }
            var reason: String?
            var output: String?
            var local = !settings.enabled
            if settings.enabled {
                do {
                    output = try await service.limited(request, config: settings, speed: tier)
                } catch {
                    guard !Task.isCancelled, self?.token == id else { return }
                    reason = (error as? ExpressionFailure ?? .network).localizedDescription
                    local = settings.fallback && (error as? ExpressionFailure) != .clarify
                }
            }
            guard !Task.isCancelled, self?.token == id else { return }
            if local {
                self?.note = (reason ?? "") + "正在使用本地中译日…"
                do {
                    guard !request.input.unicodeScalars.contains(where: { (0x3041...0x30ff).contains($0.value) }) else {
                        throw ExpressionFailure.resource
                    }
                    output = try await service.translate(request.input)
                } catch {
                    reason = (reason ?? "") + (request.input.unicodeScalars.contains(where: { (0x3041...0x30ff).contains($0.value) })
                        ? "日语草稿需要 AI 生成。" : ExpressionFailure.resource.localizedDescription)
                }
            }
            guard let self, self.token == id, !Task.isCancelled else { return }
            self.working = false
            self.token = nil
            self.task = nil
            guard let output, !output.isEmpty else {
                self.failed = true
                self.note = reason ?? ExpressionFailure.invalid.localizedDescription
                return
            }
            self.stopBack()
            let result = ExpressionVersion(text: output, local: local, seconds: ProcessInfo.processInfo.systemUptime-start)
            let rewriting = edit != nil || self.current?.input == request.input
            self.log.append(result, input: request.input, rewriting: rewriting)
            self.note = reason
            self.autoBack()
        }
        task = job
        return job
    }

    func restore(_ item: ExpressionRecord) {
        suspend()
        draft = item.input
        log.restore(item)
        autoBack()
    }
    func undo() {
        suspend()
        log.undo()
        draft = current?.input ?? ""
        autoBack()
    }
    func autoBack() {
        if defaults.bool(forKey: "expression.back") { backTranslate() }
    }
    func backTranslate() {
        guard let version = current?.version, version.translation == nil, !translating else { return }
        let id = UUID(), service = services
        backToken = id
        translating = true
        backError = nil
        backTask = Task { [weak self] in
            guard !Task.isCancelled, self?.backToken == id else { return }
            let result = try? await service.backTranslate(version.text)
            guard let self, self.backToken == id, !Task.isCancelled else { return }
            self.translating = false
            self.backToken = nil
            if let result { self.log.translate(result, id: version.id) }
            else { self.backError = "回译失败，请检查本地日中翻译资源。" }
        }
    }

    func isSaved(_ item: ExpressionRecord) -> Bool {
        favorites.contains { $0.version.text == item.version.text && $0.input == item.input }
    }
    func favorite(_ item: ExpressionRecord) {
        if isSaved(item) {
            favorites.removeAll { $0.version.text == item.version.text && $0.input == item.input }
        } else {
            // A saved expression cannot retain the other drafts or a meeting identifier.
            var saved = item.version
            saved.previousIndex = nil
            favorites.insert(ExpressionRecord(input: item.input, versions: [saved], index: 0), at: 0)
        }
        defaults.set(try? JSONEncoder().encode(favorites), forKey: "expression.saved")
    }
}
