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
    private(set) var finalLatency = LatencyWindow()
    private(set) var previewIntervals = LatencyWindow()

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
    private(set) var segments: [Segment] = []
    private(set) var provisional: String = ""
    private(set) var timing = CaptionTiming()
    private(set) var events = RecognitionCounters()
    private var provisionalSpan: AudioSpan?
    // All finalized rows remain in memory for this meeting. No disk persistence.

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
        stop(); segments.removeAll()
        timing = CaptionTiming(); events = RecognitionCounters()
    }
    mutating func accept(_ event: RecognitionEvent, elapsed: TimeInterval? = nil) -> WorkToken? {
        guard session == event.session, event.span.valid else { return nil }
        let oldPreview = provisional
        let token = apply(event)
        events.record(event, acceptedFinal: token != nil, elapsed: elapsed)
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
        guard session == event.session, event.span.valid else { return nil }
        let text = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Rows stay sorted and non-overlapping. Find the first possible overlap
        // without scanning the entire meeting on every volatile callback.
        let first = firstEnding(after: event.span.start)
        var upper = first
        while upper < segments.count, segments[upper].span.start < event.span.end { upper += 1 }
        let overlapping = first..<upper
        if !event.final {
            guard overlapping.isEmpty else { return nil }
            if let old = provisionalSpan, event.span.end < old.start { return nil }
            provisional = text; provisionalSpan = text.isEmpty ? nil : event.span
            return nil
        }
        // A late final for an earlier range must not clear a newer preview.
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
        segments.insert(row, at: first)
        return token(for: row)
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


/// Width guard avoids interpreting a portrait keyboard resize as rotation.
enum MeetingLayoutPolicy {
    static func usesLandscape(width: Double, height: Double) -> Bool {
        width >= 500 && width > height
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
    private(set) var finalCallbacks = 0
    private(set) var acceptedFinals = 0
    private(set) var latestAudioEnd: TimeInterval = 0
    private(set) var latestCallbackAt: TimeInterval?
    mutating func record(_ event: RecognitionEvent, acceptedFinal: Bool, elapsed: TimeInterval?) {
        if event.final {
            finalCallbacks += 1
            if acceptedFinal { acceptedFinals += 1 }
        } else { volatileCallbacks += 1 }
        latestAudioEnd = max(latestAudioEnd, Double(event.span.end) / 1_000_000)
        if let elapsed, elapsed.isFinite { latestCallbackAt = elapsed }
    }
}

/// Final translations wait in FIFO order; no row is silently discarded.
/// A cancelled SDK task retains its active slot until it actually exits.
struct TranslationWorkQueue: Sendable {
    private(set) var pending: [WorkToken] = []
    private(set) var inFlight: Set<WorkToken> = []
    var isEmpty: Bool { pending.isEmpty && inFlight.isEmpty }
    @discardableResult mutating func enqueue(_ token: WorkToken) -> Bool {
        guard !pending.contains(token), !inFlight.contains(token) else { return false }
        pending.append(token); return true
    }
    mutating func next() -> WorkToken? {
        guard inFlight.count < 2, !pending.isEmpty else { return nil }
        let token = pending.removeFirst(); inFlight.insert(token); return token
    }
    mutating func finish(_ token: WorkToken) { inFlight.remove(token) }
    mutating func discardPending(keeping valid: (WorkToken) -> Bool) { pending = pending.filter(valid) }
    mutating func clearPending() { pending.removeAll() }
}

/// Worker-side measurements; publish only sampled scalar summaries to the UI.
struct AudioMetrics: Sendable {
    private(set) var inputSeconds: Double = 0
    private(set) var submittedSeconds: Double = 0
    private(set) var buffers = 0
    private(set) var rmsDB: Double = -80
    private(set) var peakDB: Double = -80
    private(set) var nearClipSamples = 0
    private(set) var quietSeconds: Double = 0
    private(set) var sampledAt: TimeInterval?
    private var quietSince: TimeInterval?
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
