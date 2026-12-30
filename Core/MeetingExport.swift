import Foundation

extension SavedMeeting {
    var exportSource: MeetingExport {
        MeetingExport(lines: lines, startedAt: startedAt, title: title)
    }
}

/// One meeting only. Never pass service settings, search results or live recognition state.
struct MeetingExport: Sendable {
    enum Format: String, CaseIterable, Sendable {
        case text = "TXT", markdown = "Markdown"
        var suffix: String { self == .text ? "txt" : "md" }
    }

    enum Part: String, CaseIterable, Sendable {
        case summary = "会议摘要", tasks = "待办事项", japanese = "日语原文", chinese = "中文译文"
    }

    let lines: [SavedMeeting.Line]
    let startedAt: Date
    var title: String?
    var items: [MeetingDigest.Item] = []
    var owners: [Int: String] = [:]
    var reviewed: Set<Int> = []

    var available: Set<Part> {
        var parts = Set<Part>()
        if lines.contains(where: { !$0.japanese.isEmpty }) { parts.insert(.japanese) }
        if lines.contains(where: { !($0.chinese ?? "").isEmpty }) { parts.insert(.chinese) }
        if items.contains(where: { $0.kind != .task }) { parts.insert(.summary) }
        if items.contains(where: { $0.kind == .task }) { parts.insert(.tasks) }
        return parts
    }

    var defaults: Set<Part> {
        let choices = available
        let digest = choices.intersection([.summary, .tasks])
        return digest.isEmpty ? choices : digest
    }

    func fileName(_ format: Format) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "KikuMeet-\(formatter.string(from: startedAt)).\(format.suffix)"
    }

    private func timestamp(_ us: Int64) -> String {
        let s = max(0, us) / 1_000_000
        return String(format: "%02lld:%02lld:%02lld", s / 3600, s / 60 % 60, s % 60)
    }

    func render(_ format: Format, parts: Set<Part>, includeTitle: Bool = false) -> String? {
        let selected = available.intersection(parts)
        guard !selected.isEmpty else { return nil }
        let md = format == .markdown
        // Keep untrusted captions, model responses and titles from creating Markdown links or HTML.
        func literal(_ input: String) -> String {
            let line = input.components(separatedBy: .newlines).joined(separator: " ")
                .replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespaces)
            guard md else { return line }
            var result = ""
            for scalar in line.unicodeScalars {
                if "\\\u{60}*_{}[]()<>#+-.!|~&:".unicodeScalars.contains(scalar) { result.append("\\") }
                result.unicodeScalars.append(scalar)
            }
            return result
        }
        let heading = includeTitle ? title.map(literal) ?? "会议记录" : "会议记录"
        var blocks = [(md ? "# " : "") + heading, MeetingDate.text(startedAt)]
        let join = md ? "  \n" : "\n"
        func section(_ name: String) { blocks.append((md ? "## " : "") + name) }
        if !selected.isDisjoint(with: [.summary, .tasks]) {
            blocks.append("整理结果仅供参考，请核对原文。")
            for kind in MeetingDigest.Kind.allCases {
                guard selected.contains(kind == .task ? .tasks : .summary) else { continue }
                let points = items.filter { $0.kind == kind }
                guard !points.isEmpty else { continue }
                section(kind == .task ? "待办事项" : kind.rawValue)
                for item in points {
                    var row = [(md ? "- " : "• ") + literal(item.text)]
                    if kind == .task {
                        let owner = literal(owners[item.id] ?? item.owner ?? "")
                        let field = owners[item.id] == nil ? "负责人" : "负责人（手动）"
                        row.append("\(field)　\(owner.isEmpty ? "待确认" : owner)　期限　\(literal(item.deadline ?? "待确认"))")
                        row.append(reviewed.contains(item.id) ? "已核对原文" : "未核对原文")
                    }
                    row.append("\(item.generated ? "AI" : "摘录") · 来源 #\(item.source.line + 1) · \(timestamp(item.source.startUS))")
                    blocks.append(row.joined(separator: join))
                }
            }
        }
        if !selected.isDisjoint(with: [.japanese, .chinese]) {
            section("定稿字幕")
            for (index, line) in lines.enumerated() {
                var row = ["第 \(index + 1) 条 · \(timestamp(line.startUS))"]
                if selected.contains(.japanese) { row.append("日　" + literal(line.japanese)) }
                if selected.contains(.chinese) {
                    let translation = literal(line.chinese ?? "")
                    row.append("中　" + (translation.isEmpty ? "暂无译文" : translation))
                }
                blocks.append(row.joined(separator: join))
            }
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }
}
