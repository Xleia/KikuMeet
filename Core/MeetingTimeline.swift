import Foundation

/// Only active capture contributes to the meeting clock. Markers are separate
/// from final rows so they cannot be translated or sent as AI context.
struct MeetingTimeline: Sendable {
    struct Pause: Identifiable, Sendable {
        let id = UUID()
        let elapsed: TimeInterval
        let reason: String?
        let unfinished: String
        let previewChinese: String?
    }
    private var started: TimeInterval?
    private var accumulated: TimeInterval = 0
    private var pauses: [UUID?: [Pause]] = [:]
    private(set) var pauseCount = 0
    private(set) var resumeCount = 0

    func elapsed(at now: TimeInterval) -> TimeInterval {
        accumulated + (started.map { max(0, now - $0) } ?? 0)
    }
    mutating func start(at now: TimeInterval) {
        guard started == nil else { return }
        if pauseCount > resumeCount { resumeCount += 1 }
        started = now
    }
    mutating func freeze(at now: TimeInterval) {
        accumulated = elapsed(at: now)
        started = nil
    }
    mutating func pause(at now: TimeInterval, reason: String?, transcript: Transcript,
                        preview: PreviewTranslation = PreviewTranslation()) {
        guard started != nil else { return }
        freeze(at: now)
        let matches = preview.token?.japanese == transcript.provisional
        let marker = Pause(elapsed: accumulated, reason: reason, unfinished: transcript.provisional,
                           previewChinese: matches ? preview.chinese : nil)
        pauses[transcript.segments.last?.id, default: []].append(marker)
        pauseCount += 1
    }
    func markers(after rowID: UUID?) -> [Pause] { pauses[rowID] ?? [] }

    /// Live pause status and interruption reasons already appear in the header.
    /// Keep interrupted speech readable, and preserve diagnostics in the recap.
    func captionMarkers(after rowID: UUID?, ended: Bool) -> [Pause] {
        markers(after: rowID).filter { !$0.unfinished.isEmpty || (ended && $0.reason != nil) }
    }
}
