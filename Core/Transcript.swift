import Foundation

/// Microseconds relative to one analyzer for input, or the whole meeting for stored rows.
struct AudioSpan: Equatable, Sendable {
    let start: Int64
    let end: Int64
    var valid: Bool { start >= 0 && end > start }
    func precedes(_ other: Self) -> Bool { end <= other.start }
    func overlaps(_ other: Self) -> Bool { !precedes(other) && !other.precedes(self) }
}
struct CaptionPart: Equatable, Sendable {
    let span: AudioSpan
    var text: String
}
struct RecognitionEvent: Sendable {
    let session: UUID
    let span: AudioSpan
    let text: String
    let final: Bool
    var alternatives: [String] = []
    var parts: [CaptionPart] = []
}

/// Hold only unfinished finals. Volatile hypotheses never become part of a saved row.
struct CaptionAssembler {
    private(set) var pending: RecognitionEvent?
    private(set) var callbacks = 0

    static func holdMS(for text: String) -> Int {
        if text.count == 1 || ["ていませ", "につい", "について", "ので", "ですが", "までに", "の", "、"].contains(where: { text.hasSuffix($0) }) { return 1150 }
        return 650
    }

    mutating func flush() -> RecognitionEvent? {
        defer { pending = nil }
        return pending
    }

    mutating func accept(_ input: RecognitionEvent, late: Bool = false) -> [RecognitionEvent] {
        guard input.final, input.span.valid else { return [input] }
        callbacks += 1
        let text = input.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !late else { return [input] }
        var ready = [RecognitionEvent]()
        var next = input
        if let prior = flush() {
            if prior.session == input.session, prior.span == input.span {
                if prior.text == input.text { pending = prior; return [] }
                // The recognizer superseded the entire unpublished range.
            } else if prior.session == input.session, prior.parts.contains(CaptionPart(span: input.span, text: input.text)) {
                pending = prior
                return []
            } else if let joined = combine(prior, with: input, text: text) {
                next = joined
            } else {
                ready.append(prior)
                // Let Transcript adjudicate overlapping finals before any further joins.
                if prior.session == input.session, input.span.start < prior.span.end { return ready + [input] }
            }
        }
        if let end = text.last, "。！？!?".contains(end) || next.text.count >= 96 || next.parts.count >= 16 {
            ready.append(next)
        } else {
            pending = next
        }
        return ready
    }

    private func combine(_ prior: RecognitionEvent, with input: RecognitionEvent, text: String) -> RecognitionEvent? {
        let gap = input.span.start - prior.span.end
        let previous = prior.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let boundary = ["別件", "次に", "ところで", "話は変わ", "はい、", "いいえ、"].contains { text.hasPrefix($0) }
        let maxGap: Int64 = Self.holdMS(for: previous) > 650 ? 800_000 : 400_000
        guard prior.session == input.session, (0...maxGap).contains(gap),
              !boundary, !text.contains("："), !text.contains(": "),
              previous != text, prior.text.count + input.text.count <= 96,
              input.span.end - prior.span.start <= 12_000_000 else { return nil }
        let parts = prior.parts.isEmpty ? [CaptionPart(span: prior.span, text: prior.text)] : prior.parts
        return RecognitionEvent(session: input.session, span: .init(start: prior.span.start, end: input.span.end),
                                text: prior.text + input.text, final: true,
                                alternatives: prior.alternatives.prefix(2).map { $0 + input.text }
                                    + input.alternatives.prefix(2).map { prior.text + $0 },
                                parts: parts + [CaptionPart(span: input.span, text: input.text)])
    }
}
struct SourceToken: Equatable, Sendable {
    let session: UUID
    let segment: UUID
    let revision: Int
}
struct WorkToken: Hashable, Sendable {
    let session: UUID
    let segment: UUID
    let revision: Int
    let attempt: Int
}
enum FinalDecision: Sendable {
    case insertion, replay, revision, replacement(removed: Int), empty, ambiguous
}
struct TranscriptChange: Sendable {
    let translation: WorkToken?
    let invalidatesWork: Bool
    let latestChanged: Bool
    static let unchanged = TranscriptChange(translation: nil, invalidatesWork: false, latestChanged: false)
}
enum TranslationState: Equatable, Sendable {
    case pending, translated(String), failed(String)
}
struct Segment: Identifiable, Equatable, Sendable {
    let id: UUID
    var span: AudioSpan
    var japanese: String
    var revision: Int
    var translationAttempt: Int = 0
    var translation: TranslationState = .pending
    // Session-only. SavedMeeting exports the effective Japanese and its matching translation.
    var originalJapanese: String?
    var recognitionConflict: String?
    var userConfirmed = false
    var recognitionRun: UUID?
    // Only the current recognition revision. Never part of SavedMeeting or the translation input.
    var alternatives: [String] = []
    var parts: [CaptionPart] = []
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
    private(set) var finalLatency = LatencyWindow()
    private(set) var previewIntervals = LatencyWindow()

    fileprivate mutating func endPreview() { lastPreviewAt = nil }

    fileprivate mutating func record(_ event: RecognitionEvent, text: String, elapsed: TimeInterval) {
        guard !text.isEmpty else { lastPreviewAt = nil; return }
        if firstTextMS == nil {
            firstTextMS = max(0, elapsed * 1000 - Double(event.span.start) / 1000)
            firstTextCount = text.count
        }
        if event.final {
            let lag = max(0, elapsed * 1000 - Double(event.span.end) / 1000)
            finalLagMS = lag
            finalLatency.add(lag)
            lastPreviewAt = nil
        } else {
            previewCount += 1
            if let previous = lastPreviewAt {
                let gap = max(0, elapsed - previous) * 1000
                lastPreviewGapMS = gap; previewIntervals.add(gap)
            }
            lastPreviewAt = elapsed
        }
    }
}

/// Value type; all mutations are serialized by the caller (MainActor in the app).
struct Transcript: Sendable {
    private(set) var session: UUID?
    // Recognition restarts at zero. Final translation work belongs to the longer-lived meeting.
    private var recognitionID: UUID?
    private var offsetUS: Int64 = 0
    private(set) var segments: [Segment] = []
    private(set) var provisional: String = ""
    private(set) var timing = CaptionTiming()
    private(set) var events = RecognitionCounters()
    private var indexByID: [UUID: Int] = [:]
    private var provisionalSpan: AudioSpan?
    // All finalized rows remain in memory for this meeting. No disk persistence.
    func overlapsHistory(_ event: RecognitionEvent) -> Bool {
        guard let last = segments.last else { return false }
        return event.span.start < last.span.end - offsetUS
    }

    func nearbyJapanese(for row: Segment) -> String {
        guard let i = indexByID[row.id], let run = row.recognitionRun else { return "" }
        return segments[max(0, i - 2)...min(segments.count - 1, i + 2)]
            .filter { $0.id != row.id && $0.recognitionRun == run &&
                max(row.span.start - $0.span.end, $0.span.start - row.span.end) <= 30_000_000 }
            .map { String($0.japanese.prefix(120)) }.joined(separator: "\n")
    }

    mutating func begin(_ id: UUID = UUID()) -> UUID {
        clear(); session = id; recognitionID = id; return id
    }
    mutating func pauseRecognition() {
        recognitionID = nil
        provisional = ""; provisionalSpan = nil
        timing.endPreview()
    }
    mutating func resumeRecognition(_ id: UUID, elapsed: TimeInterval) {
        guard session != nil, recognitionID == nil else { return }
        let elapsedUS = Int64(exactly: (elapsed * 1_000_000).rounded()) ?? 0
        offsetUS = max(segments.last?.span.end ?? 0, elapsedUS)
        recognitionID = id
    }
    mutating func stop() {
        pauseRecognition()
        session = nil
        for index in segments.indices where segments[index].translation == .pending {
            segments[index].translation = .failed("已停止；可手动重试")
        }
    }
    /// Explicit text-only retry after a stop. Never enables audio capture.
    mutating func resumeTextWork() { if session == nil { session = UUID() } }

    mutating func correct(_ target: Segment, to draft: String) -> WorkToken? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard session != nil, let index = indexByID[target.id],
              segments[index].revision == target.revision,
              segments[index].recognitionConflict == target.recognitionConflict,
              !text.isEmpty, text != segments[index].japanese else { return nil }
        let original = target.originalJapanese ?? target.japanese
        segments[index].originalJapanese = text == original ? nil : original
        segments[index].userConfirmed = true
        segments[index].recognitionConflict = nil
        segments[index].alternatives = []
        segments[index].japanese = text
        segments[index].revision += 1
        segments[index].translationAttempt = 0
        segments[index].translation = .pending
        return token(for: segments[index])
    }

    // Presentation only. No duplicated text in saved lines or task extraction.
    private var precedingRows: [Segment] {
        guard var next = segments.last, let run = next.recognitionRun else { return [] }
        var rows = [Segment]()
        var count = 0
        for previous in segments.dropLast().suffix(2).reversed() {
            guard previous.recognitionRun == run, next.span.start - previous.span.end <= 750_000,
                  CaptionLanguageRules.continues(previous.japanese, with: next.japanese),
                  previous.japanese.count + count <= 64 else { break }
            rows.insert(previous, at: 0)
            count += previous.japanese.count
            next = previous
        }
        return rows
    }
    var leadingContext: String? {
        let rows = precedingRows
        return rows.isEmpty ? nil : rows.map(\.japanese).joined()
    }
    var leadingChinese: String? {
        var parts = [String]()
        for row in precedingRows {
            guard case .translated(let value) = row.translation else { return nil }
            parts.append(value)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
    mutating func clear() {
        self = Transcript()
    }
    mutating func accept(_ event: RecognitionEvent, elapsed: TimeInterval? = nil) -> WorkToken? {
        ingest(event, elapsed: elapsed).translation
    }
    mutating func ingest(_ input: RecognitionEvent, elapsed: TimeInterval? = nil) -> TranscriptChange {
        guard recognitionID == input.session, input.span.valid,
              input.span.end <= Int64.max - offsetUS,
              input.parts.allSatisfy({ $0.span.valid && $0.span.start >= input.span.start &&
                  $0.span.end <= input.span.end }) else { return .unchanged }
        let span = AudioSpan(start: offsetUS + input.span.start, end: offsetUS + input.span.end)
        let event = RecognitionEvent(session: input.session, span: span, text: input.text, final: input.final,
                                     alternatives: input.alternatives, parts: input.parts.map {
            CaptionPart(span: .init(start: offsetUS + $0.span.start, end: offsetUS + $0.span.end), text: $0.text)
        })
        let oldPreview = provisional
        let (decision, token) = apply(event)
        events.record(event, decision: decision, elapsed: elapsed)
        if let elapsed {
            if let token, let row = row(for: token) {
                timing.record(event, text: row.japanese, elapsed: elapsed)
            } else if oldPreview != provisional {
                timing.record(event, text: provisional, elapsed: elapsed)
            }
        }
        guard let token else { return .unchanged }
        let invalidates: Bool
        switch decision {
        case .revision, .replacement: invalidates = true
        default: invalidates = false
        }
        return TranscriptChange(translation: token, invalidatesWork: invalidates,
                                latestChanged: token.segment == segments.last?.id)
    }
    // Trim only a verbatim, delimited replay. Never stitch an inferred subject or deadline
    // onto an utterance, and never use a manual correction as the recognizer's prefix.
    private func freshTail(_ event: RecognitionEvent, text: String, overlap: Range<Int>) -> RecognitionEvent? {
        guard overlap.count <= 8, let first = overlap.first, let last = overlap.last,
              event.span.end > segments[last].span.end,
              event.span.start >= segments[first].span.start else { return nil }
        let end = segments[last].span.end
        let prefix = segments[overlap].map { $0.originalJapanese ?? $0.japanese }.joined()
        let delimited = ["。", "！", "？", "、", "までに"].contains { prefix.hasSuffix($0) }
        let tail: String
        if delimited && prefix.count >= 2 && text.hasPrefix(prefix) && text.count > prefix.count {
            tail = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tail.isEmpty else { return nil }
        } else {
            // Adjacent utterances can share a few audio frames. Require a sentence end,
            // <10% overlap on both sides and no matching text at the seam.
            let shared = end - event.span.start
            guard first == last, !segments[first].userConfirmed, shared <= 80_000,
                  shared < (end - segments[first].span.start) / 10,
                  shared < (event.span.end - event.span.start) / 10,
                  let stop = prefix.last, "。！？".contains(stop), !text.isEmpty,
                  !text.hasPrefix(prefix), !prefix.hasSuffix(text) else { return nil }
            let stem = prefix.dropLast()
            guard !stem.isEmpty else { return nil }
            for n in 1...min(stem.count, text.count) where stem.suffix(n) == text.prefix(n) {
                return nil
            }
            tail = text
        }
        return RecognitionEvent(session: event.session, span: AudioSpan(start: end, end: event.span.end),
                                text: tail, final: event.final)
    }
    private mutating func apply(_ event: RecognitionEvent) -> (FinalDecision?, WorkToken?) {
        let text = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Rows stay sorted and non-overlapping. Find the first possible overlap
        // without scanning the entire meeting on every volatile callback.
        let first = firstEnding(after: event.span.start)
        var upper = first
        while upper < segments.count, segments[upper].span.start < event.span.end { upper += 1 }
        let overlapping = first..<upper
        if !overlapping.isEmpty, let tail = freshTail(event, text: text, overlap: overlapping) {
            return apply(tail)
        }
        if !event.final {
            guard overlapping.isEmpty else { return (nil, nil) }
            if let old = provisionalSpan, event.span.precedes(old) { return (nil, nil) }
            provisional = text; provisionalSpan = text.isEmpty ? nil : event.span
            return (nil, nil)
        }
        // A late final for an earlier range must not clear a newer preview.
        if let span = provisionalSpan, span.overlaps(event.span) || span.end <= event.span.end {
            provisional = ""; provisionalSpan = nil
        }
        guard !text.isEmpty else { return (.empty, nil) }
        let alternatives = Array(event.alternatives.lazy.filter {
            !$0.isEmpty && $0 != text && $0.utf8.count <= 1536
        }.prefix(4))
        if overlapping.count > 1, let first = overlapping.first, let last = overlapping.last,
           event.span.start >= segments[first].span.start, event.span.end == segments[last].span.end,
           segments[overlapping].map({ $0.originalJapanese ?? $0.japanese }).joined() == text {
            return (.replay, nil)
        }
        // A replay of the first syllable must not truncate the rest of a joined row.
        if overlapping.count == 1, let index = overlapping.first, !segments[index].parts.isEmpty,
           event.span != segments[index].span, event.span.start >= segments[index].span.start,
           event.span.end <= segments[index].span.end {
            var parts = segments[index].parts
            guard let part = parts.firstIndex(where: { $0.span == event.span }) else { return (.ambiguous, nil) }
            if parts[part].text.trimmingCharacters(in: .whitespacesAndNewlines) == text { return (.replay, nil) }
            parts[part].text = event.text
            return apply(RecognitionEvent(session: event.session, span: segments[index].span,
                                          text: parts.map(\.text).joined(), final: true, parts: parts))
        }
        if let index = overlapping.first(where: { segments[$0].userConfirmed }) {
            let row = segments[index]
            if overlapping.count == 1, event.span == row.span,
               text == row.originalJapanese || text == row.japanese { return (.replay, nil) }
            // Never apply a recognizer's multi-row replacement to an edited time range.
            segments[index].recognitionConflict = text
            return (.ambiguous, nil)
        }
        if overlapping.count == 1, let index = overlapping.first {
            let old = segments[index]
            // Final results are normally disjoint. A replay/revision of one range is one row.
            // Never combine distinct adjacent utterances simply because their text is identical.
            if old.japanese == text || old.originalJapanese == text {
                segments[index].span = AudioSpan(start: min(old.span.start, event.span.start), end: max(old.span.end, event.span.end))
                return (.replay, nil)
            }
            // A partially overlapping final phrase is ambiguous. Keep the already-final text
            // unless the new result covers it or starts at the same time.
            guard event.span.start == old.span.start ||
                    (event.span.start <= old.span.start && event.span.end >= old.span.end) else { return (.ambiguous, nil) }
            segments[index].span = event.span
            segments[index].japanese = text
            segments[index].originalJapanese = nil
            segments[index].alternatives = alternatives
            segments[index].parts = event.parts
            segments[index].revision += 1
            segments[index].translationAttempt = 0
            segments[index].translation = .pending
            return (.revision, token(for: segments[index]))
        }
        if !overlapping.isEmpty {
            // An authoritative wider final range replaces covered rows, not concatenated text.
            guard overlapping.allSatisfy({ event.span.start <= segments[$0].span.start && event.span.end >= segments[$0].span.end }) else { return (.ambiguous, nil) }
            for index in overlapping { indexByID.removeValue(forKey: segments[index].id) }
        }
        let row = Segment(id: UUID(), span: event.span, japanese: text, revision: 0,
                          recognitionRun: event.session, alternatives: alternatives, parts: event.parts)
        // The normal append updates only one index. A late insertion or a
        // replacement shifts the suffix, so rebuild only that part.
        segments.replaceSubrange(overlapping, with: CollectionOfOne(row))
        for index in first..<segments.count { indexByID[segments[index].id] = index }
        let decision: FinalDecision = overlapping.isEmpty ? .insertion : .replacement(removed: overlapping.count)
        return (decision, token(for: row))
    }
    private func firstEnding(after time: Int64) -> Int {
        var low = 0, high = segments.count
        while low < high {
            let mid = low + (high - low) / 2
            if segments[mid].span.end <= time { low = mid + 1 }
            else { high = mid }
        }
        return low
    }
    var latestSource: SourceToken? {
        guard let session, let row = segments.last else { return nil }
        return SourceToken(session: session, segment: row.id, revision: row.revision)
    }
    private func token(for row: Segment) -> WorkToken? {
        session.map { WorkToken(session: $0, segment: row.id, revision: row.revision, attempt: row.translationAttempt) }
    }
    private func index(for token: WorkToken) -> Int? {
        guard session == token.session, let index = indexByID[token.segment],
              segments[index].revision == token.revision,
              segments[index].translationAttempt == token.attempt else { return nil }
        return index
    }
    func matches(_ token: WorkToken) -> Bool { index(for: token) != nil }
    func row(for token: WorkToken) -> Segment? { index(for: token).map { segments[$0] } }
    func rows(before id: UUID) -> ArraySlice<Segment>? {
        guard let index = indexByID[id] else { return nil }
        return segments[..<index]
    }
    func row(id: UUID) -> Segment? { indexByID[id].map { segments[$0] } }
    mutating func complete(_ token: WorkToken, _ result: TranslationState) -> Bool {
        guard let index = index(for: token) else { return false }
        guard segments[index].translation == .pending else { return false }
        segments[index].translation = result; return true
    }
    mutating func autoCorrect(_ target: Segment, to value: String) -> WorkToken? {
        guard !target.userConfirmed, target.originalJapanese == nil,
              let token = correct(target, to: value), let index = index(for: token) else { return nil }
        segments[index].userConfirmed = false
        segments[index].alternatives = target.alternatives
        return token
    }

    mutating func enhance(_ token: WorkToken, chinese: String) -> Bool {
        guard let index = index(for: token), segments[index].recognitionConflict == nil,
              !chinese.isEmpty else { return false }
        segments[index].translation = .translated(chinese)
        return true
    }

    mutating func retry(_ id: UUID) -> WorkToken? {
        guard session != nil, let index = indexByID[id], case .failed = segments[index].translation else { return nil }
        segments[index].translationAttempt += 1; segments[index].translation = .pending
        return token(for: segments[index])
    }
}

enum InputKind: String, CaseIterable, Sendable {
    // Keep v021.input compatible. Display names must not change the saved choice.
    case microphone = "内置麦克风", external = "USB 音频输入"
    var title: String { self == .external ? "外接有线音频" : rawValue }
}
struct InputIdentity: Equatable, Sendable {
    let uid: String
    let port: AudioPort
    var kind: InputKind? { port.kind }
}
struct RouteGuard: Sendable {
    let expected: InputIdentity
    func permits(_ actual: InputIdentity?) -> Bool {
        expected.kind != nil && !expected.uid.isEmpty && actual == expected
    }
    func permits(_ actual: [InputIdentity]) -> Bool { actual.count == 1 && permits(actual.first) }
}


/// Width guard avoids interpreting a portrait keyboard resize as rotation.
enum MeetingLayoutPolicy {
    static func usesLandscape(width: Double, height: Double) -> Bool {
        width >= 500 && width > height
    }

    static func captionShare(side: Bool, expanded: Bool, quoting: Bool = false, fullQuote: Bool = false) -> CGFloat {
        if quoting && !expanded { return side ? 0.62 : (fullQuote ? 0.38 : 0.48) }
        if side { return expanded ? 0.35 : 0.65 }
        return expanded ? 0.30 : 0.60
    }
}
struct HistoryFollowState: Equatable, Sendable {
    private(set) var following = true
    mutating func userScrolled() { following = false }
    mutating func userMoved(distanceFromBottom: Double) {
        if distanceFromBottom.isFinite && distanceFromBottom > 24 { following = false }
    }
    mutating func goToLatest() { following = true }
    mutating func reset() { following = true }
}


/// A bounded numeric window only; no transcript or audio is stored here.
struct LatencyWindow: Sendable {
    private(set) var samples: [Double] = []
    private(set) var totalCount = 0
    mutating func add(_ value: Double) {
        guard value.isFinite, value >= 0 else { return }
        totalCount += 1
        samples.append(value)
        if samples.count > 256 { samples.removeFirst(samples.count - 256) }
    }
    var mean: Double? { samples.isEmpty ? nil : samples.reduce(0, +) / Double(samples.count) }
    func percentile(_ fraction: Double) -> Double? {
        guard !samples.isEmpty, fraction.isFinite, fraction >= 0, fraction <= 1 else { return nil }
        let ordered = samples.sorted()
        return ordered[max(0, Int(ceil(fraction * Double(ordered.count))) - 1)]
    }
}

struct RecognitionCounters: Sendable {
    private(set) var volatileCallbacks = 0
    private(set) var insertions = 0
    private(set) var revisions = 0
    private(set) var replays = 0
    private(set) var replacements = 0
    private(set) var removedRows = 0
    private(set) var emptyFinals = 0
    private(set) var ambiguousFinals = 0
    var acceptedFinals: Int { insertions + revisions + replacements }
    var finalCallbacks: Int { acceptedFinals + replays + emptyFinals + ambiguousFinals }
    private(set) var latestAudioEnd: TimeInterval = 0
    private(set) var latestCallbackAt: TimeInterval?
    mutating func record(_ event: RecognitionEvent, decision: FinalDecision?, elapsed: TimeInterval?) {
        switch decision {
        case .insertion: insertions += 1
        case .revision: revisions += 1
        case .replay: replays += 1
        case .replacement(let count): replacements += 1; removedRows += count
        case .empty: emptyFinals += 1
        case .ambiguous: ambiguousFinals += 1
        case nil: volatileCallbacks += 1
        }
        latestAudioEnd = max(latestAudioEnd, Double(event.span.end) / 1_000_000)
        if let elapsed, elapsed.isFinite { latestCallbackAt = elapsed }
    }
}

/// Final translations wait in FIFO order; no row is silently discarded.
/// A cancelled SDK task retains its active slot until it actually exits.
struct TranslationWorkQueue: Sendable {
    private(set) var pending: ArraySlice<WorkToken> = []
    private var queued: Set<WorkToken> = []
    private(set) var inFlight: Set<WorkToken> = []
    var isEmpty: Bool { pending.isEmpty && inFlight.isEmpty }
    @discardableResult mutating func enqueue(_ token: WorkToken) -> Bool {
        guard !inFlight.contains(token), queued.insert(token).inserted else { return false }
        pending.append(token)
        return true
    }
    mutating func next() -> WorkToken? {
        guard inFlight.count < 2, let token = pending.popFirst() else { return nil }
        queued.remove(token)
        // Release consumed storage periodically, without shifting every dequeue.
        if pending.isEmpty { pending = [] }
        else if pending.startIndex >= 256 && pending.startIndex >= pending.count {
            pending = ArraySlice(Array(pending))
        }
        inFlight.insert(token)
        return token
    }
    mutating func finish(_ token: WorkToken) { inFlight.remove(token) }
    mutating func discardPending(keeping valid: (WorkToken) -> Bool) {
        pending = ArraySlice(pending.filter(valid))
        queued = Set(pending)
    }
    mutating func clearPending() { pending = []; queued.removeAll() }
}

/// Worker-side measurements; publish only sampled scalar summaries to the UI.
struct AudioMetrics: Sendable {
    var wired: WiredLevels?
    private(set) var inputSeconds: Double = 0
    private(set) var submittedSeconds: Double = 0
    private(set) var buffers = 0
    private(set) var rmsDB: Double = -80
    private(set) var peakDB: Double = -80
    private(set) var nearClipSamples = 0
    private(set) var quietSeconds: Double = 0
    private(set) var sampledAt: TimeInterval?
    private var quietSince: TimeInterval?
    // Counts accumulate across runs. Instantaneous levels and quiet time restart.
    func addingTotals(from prior: AudioMetrics) -> AudioMetrics {
        var result = self
        result.inputSeconds += prior.inputSeconds
        result.submittedSeconds += prior.submittedSeconds
        result.buffers += prior.buffers
        result.nearClipSamples += prior.nearClipSamples
        return result
    }
    mutating func recordInput(frames: Int, rate: Double) {
        guard frames > 0, rate.isFinite, rate > 0 else { return }
        buffers += 1; inputSeconds += Double(frames) / rate
    }
    mutating func recordSubmitted(frames: Int, rate: Double) {
        guard frames > 0, rate.isFinite, rate > 0 else { return }
        submittedSeconds += Double(frames) / rate
    }
    mutating func sample(rms: Double, peak: Double, uptime: TimeInterval) {
        guard rms.isFinite, peak.isFinite, uptime.isFinite else { return }
        rmsDB = rms; peakDB = peak; sampledAt = uptime
        if peak >= -1 { nearClipSamples += 1 }
        if rms <= -50 {
            if quietSince == nil { quietSince = uptime }
            quietSeconds = max(0, uptime - (quietSince ?? uptime))
        } else { quietSince = nil; quietSeconds = 0 }
    }
}
