import Foundation

/// Explicit allowlist. Live meeting state, provisional text, error messages and AI
/// context must never become part of the on-disk schema.
struct SavedMeeting: Codable, Identifiable, Sendable, Equatable {
    struct Line: Codable, Sendable, Equatable {
        let startUS: Int64
        let japanese: String
        let chinese: String?

        func matches(_ query: String) -> Bool {
            japanese.localizedStandardContains(query) || chinese?.localizedStandardContains(query) == true
        }
    }

    let version: Int
    let id: UUID
    let startedAt: Date
    let title: String
    let lines: [Line]

    init?(id: UUID, startedAt: Date, title: String, segments: [Segment]) {
        guard !segments.isEmpty else { return nil }
        self.version = 1
        self.id = id
        self.startedAt = startedAt
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = trimmed.isEmpty ? "未命名会议" : String(trimmed.prefix(80))
        self.lines = segments.map { segment in
            let chinese: String?
            if case .translated(let text) = segment.translation { chinese = text }
            else { chinese = nil }
            return Line(startUS: segment.span.start, japanese: segment.japanese, chinese: chinese)
        }
    }

    func matches(_ query: String, day: Date?, calendar: Calendar = .current) -> Bool {
        if let day, !calendar.isDate(startedAt, inSameDayAs: day) { return false }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || title.localizedStandardContains(term) || lines.contains { $0.matches(term) }
    }
}
