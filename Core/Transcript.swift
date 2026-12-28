import Foundation

/// Analyzer time in microseconds, relative to the current capture session.
struct AudioSpan: Equatable, Sendable {
    let start: Int64
    let end: Int64
    var valid: Bool { start >= 0 && end > start }
    func overlaps(_ other: Self) -> Bool { start < other.end && other.start < end }
}
struct RecognitionEvent: Sendable {
    let session: UUID
    let span: AudioSpan
    let text: String
    let final: Bool
}
struct WorkToken: Hashable, Sendable {
    let session: UUID
    let segment: UUID
    let revision: Int
}
enum TranslationState: Equatable, Sendable {
    case pending, translated(String), failed(String)
}
struct Segment: Identifiable, Equatable, Sendable {
    let id: UUID
    var span: AudioSpan
    var japanese: String
    var revision: Int
    var translation: TranslationState = .pending
}

/// Timing of accepted text changes, using seconds since capture started.
/// Keep only counters and timestamps, never a second copy of the transcript.
struct CaptionTiming: Sendable {
    private(set) var firstTextMS: Double?
    private(set) var firstTextCount = 0
    private(set) var previewCount = 0
    private(set) var lastPreviewGapMS: Double?
    private(set) var finalLagMS: Double?
    private var lastPreviewAt: TimeInterval?

    fileprivate mutating func record(_ event: RecognitionEvent, text: String, elapsed: TimeInterval) {
        guard !text.isEmpty else { lastPreviewAt = nil; return }
        if firstTextMS == nil {
            firstTextMS = max(0, elapsed * 1000 - Double(event.span.start) / 1000)
            firstTextCount = text.count
        }
        if event.final {
            finalLagMS = max(0, elapsed * 1000 - Double(event.span.end) / 1000)
            lastPreviewAt = nil
        } else {
            previewCount += 1
            if let previous = lastPreviewAt { lastPreviewGapMS = max(0, elapsed - previous) * 1000 }
            lastPreviewAt = elapsed
        }
    }
}

/// Value type; all mutations are serialized by the caller (MainActor in the app).
struct Transcript: Sendable {
    private(set) var session: UUID?
    private(set) var segments: [Segment] = []
    private(set) var provisional: String = ""
    private(set) var timing = CaptionTiming()
    private var provisionalSpan: AudioSpan?
    // Once an old row is evicted, reject results in its time range without retaining its text.
    private var retiredThrough: Int64 = 0
    static let limit = 12

    mutating func begin(_ id: UUID = UUID()) -> UUID {
        clear(); session = id; return id
    }
    mutating func stop() {
        session = nil; provisional = ""; provisionalSpan = nil
        for index in segments.indices where segments[index].translation == .pending {
            segments[index].translation = .failed("已停止；可手动重试")
        }
    }
    /// Explicit text-only retry after a stop. Never enables audio capture.
    mutating func resumeTextWork() { if session == nil { session = UUID() } }
    mutating func clear() {
        stop(); segments.removeAll(); retiredThrough = 0
        timing = CaptionTiming()
    }
    mutating func accept(_ event: RecognitionEvent, elapsed: TimeInterval? = nil) -> WorkToken? {
        let oldPreview = provisional
        let token = apply(event)
        if let elapsed {
            if let token, let row = row(for: token) {
                timing.record(event, text: row.japanese, elapsed: elapsed)
            } else if oldPreview != provisional {
                timing.record(event, text: provisional, elapsed: elapsed)
            }
        }
        return token
    }
    private mutating func apply(_ event: RecognitionEvent) -> WorkToken? {
        guard session == event.session, event.span.valid, event.span.start >= retiredThrough else { return nil }
        let text = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let overlapping = segments.indices.filter { segments[$0].span.overlaps(event.span) }
        if !event.final {
            guard overlapping.isEmpty else { return nil }
            if let old = provisionalSpan, event.span.end < old.start { return nil }
            provisional = text; provisionalSpan = text.isEmpty ? nil : event.span
            return nil
        }
        if let span = provisionalSpan, span.overlaps(event.span) || span.end <= event.span.end {
            provisional = ""; provisionalSpan = nil
        }
        guard !text.isEmpty else { return nil }
        if overlapping.count == 1, let index = overlapping.first {
            let old = segments[index]
            // Final results are normally disjoint. A replay/revision of one range is one row.
            // Never combine distinct adjacent utterances simply because their text is identical.
            if old.japanese == text {
                segments[index].span = AudioSpan(start: min(old.span.start, event.span.start), end: max(old.span.end, event.span.end))
                return nil
            }
            // A partially overlapping final phrase is ambiguous. Keep the already-final text
            // unless the new result covers it or starts at the same time.
            guard event.span.start == old.span.start ||
                    (event.span.start <= old.span.start && event.span.end >= old.span.end) else { return nil }
            segments[index].span = event.span
            segments[index].japanese = text
            segments[index].revision += 1
            segments[index].translation = .pending
            return token(for: segments[index])
        }
        if !overlapping.isEmpty {
            // An authoritative wider final range replaces covered rows, not concatenated text.
            guard overlapping.allSatisfy({ event.span.start <= segments[$0].span.start && event.span.end >= segments[$0].span.end }) else { return nil }
            for index in overlapping.reversed() { segments.remove(at: index) }
        }
        let row = Segment(id: UUID(), span: event.span, japanese: text, revision: 0)
        segments.append(row); segments.sort { $0.span.start < $1.span.start }
        while segments.count > Self.limit {
            let old = segments.removeFirst(); retiredThrough = max(retiredThrough, old.span.end)
        }
        return segments.contains(where: { $0.id == row.id }) ? token(for: row) : nil
    }
    func token(for row: Segment) -> WorkToken? {
        session.map { WorkToken(session: $0, segment: row.id, revision: row.revision) }
    }
    func matches(_ token: WorkToken) -> Bool {
        session == token.session && segments.contains { $0.id == token.segment && $0.revision == token.revision }
    }
    func row(for token: WorkToken) -> Segment? {
        guard matches(token) else { return nil }
        return segments.first { $0.id == token.segment }
    }
    mutating func complete(_ token: WorkToken, _ result: TranslationState) -> Bool {
        guard matches(token), let index = segments.firstIndex(where: { $0.id == token.segment }) else { return false }
        guard segments[index].translation == .pending else { return false }
        segments[index].translation = result; return true
    }
    mutating func retry(_ id: UUID) -> WorkToken? {
        guard session != nil, let index = segments.firstIndex(where: { $0.id == id }), case .failed = segments[index].translation else { return nil }
        segments[index].revision += 1; segments[index].translation = .pending
        return token(for: segments[index])
    }
}

enum InputKind: String, CaseIterable, Sendable { case microphone = "内置麦克风", external = "USB 音频输入" }
struct InputIdentity: Equatable, Sendable {
    let uid: String
    let kind: InputKind
}
struct RouteGuard: Sendable {
    let expected: InputIdentity
    func permits(_ actual: [InputIdentity]) -> Bool { actual == [expected] }
}
