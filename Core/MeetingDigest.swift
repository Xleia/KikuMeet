import Foundation

/// In-memory only. Each source is a sentence in an original final caption.
enum MeetingDigest {
    enum Kind: String, CaseIterable, Sendable {
        case done = "已完成", progress = "进行中", issue = "问题", risk = "风险", open = "待确认", task = "待办"
    }

    struct Source: Sendable, Identifiable {
        let id: Int
        let line: Int
        let startUS: Int64
        let japanese: String
        let translation: String?
    }

    struct Proposal: Sendable {
        let id: Int
        let kind: Kind
        let text: String
    }

    struct Item: Identifiable, Sendable {
        var id: Int { source.id }
        let source: Source
        let kind: Kind
        let text: String
        let generated: Bool
        let owner: String?
        let deadline: String?
    }

    static func sources(_ lines: [SavedMeeting.Line]) -> [Source] {
        var result = [Source]()
        for (index, line) in lines.enumerated() {
            var sentence = ""
            var parts = [String]()
            for character in line.japanese {
                sentence.append(character)
                if "。！？!?\n".contains(character) {
                    parts.append(sentence)
                    sentence = ""
                }
            }
            parts.append(sentence)
            let texts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }
            for text in texts {
                // A translation of a multi-sentence caption can't be attributed to one sentence.
                result.append(Source(id: result.count + 1, line: index, startUS: line.startUS,
                                     japanese: text, translation: texts.count == 1 ? line.chinese : nil))
            }
        }
        return result
    }

    static let maxBytes = 1800
    static func batches(_ sources: [Source]) -> [[Source]] {
        var chunks = [[Source]](), current = [Source]()
        var bytes = 0
        for source in sources {
            let length = source.japanese.utf8.count
            if !current.isEmpty && (current.count >= 12 || bytes + length > maxBytes) {
                chunks.append(current)
                current = []
                bytes = 0
            }
            current.append(source)
            bytes += length
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    private static func has(_ text: String, _ patterns: [String]) -> Bool {
        patterns.contains { text.contains($0) }
    }
    private static func first(_ pattern: String, in text: String) -> String? {
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    private static func classify(_ text: String) -> Kind? {
        if has(text, ["不要", "中止", "取り消", "取消", "撤回", "見送", "キャンセル", "しないで", "ないでください",
                      "必要ありません", "必要はありません", "なくていい", "なくても", "やめて", "禁止"]) { return .open }
        if has(text, ["未完了", "終わっていない", "終わっていません", "できていません", "ていません",
                      "ではありません", "していない", "しません", "未対応", "未解決", "まだです",
                      "わけでは", "しなくて", "しなくても", "問題ありません", "問題はありません"]) { return .open }
        if has(text, ["恐れ", "おそれ", "リスク", "懸念", "可能性が"]) { return .risk }
        if has(text, ["お願いしますか", "でしょうか", "ましたか", "ですか", "ますか", "？", "?"]) { return .open }
        if has(text, ["よろしくお願いします", "よろしくお願いいたします", "宜しくお願いします"]) { return nil }
        if has(text, ["てください", "でください", "て下さい", "で下さい", "お願いします", "お願いいたします",
                      "をお願いしたい", "を頼みます", "を担当します", "を依頼します"]) {
            return .task
        }
        if has(text, ["未定", "未確認", "要確認", "不明", "検討中", "予定", "調整中", "かもしれ"]) { return .open }
        if first(#"(?:確認|修正|共有|提出|送付|対応|実施|更新|連絡|報告|作成|調査|実装|テスト)(?:を)?(?:します|いたします)[。！!]*$"#, in: text) != nil {
            return .task
        }
        if has(text, ["解決しました", "完了しました", "完了しています", "対応済み", "修正済み", "完了済み",
                      "完了です", "終わりました", "終えました", "完了した"]) { return .done }
        if has(text, ["障害", "不具合", "エラー", "失敗", "問題が", "遅れて", "できません", "ブロック"]) { return .issue }
        if has(text, ["対応中", "進行中", "作業中", "調査中", "確認中", "開発中", "実装中", "テスト中",
                      "進めています", "しています"]) { return .progress }
        return nil
    }

    private static func assignee(_ text: String) -> String? {
        // Do not turn a recipient (田中さんに), a speaker or a nearby name into an assignee.
        let name = #"[\p{Han}ァ-ヶA-Za-z]{1,10}(?:さん|様|君)"#
        guard let match = first("^" + name + "(?=、|,|が|は)", in: text),
              first(name, in: String(text.dropFirst(match.count))) == nil,
              !has(text, ["代わりに", "代理で", "担当未定", "担当は未定"]) else { return nil }
        return match
    }

    private static func due(_ text: String) -> String? {
        if has(text, ["未定", "未確定", "不明", "仮に", "目安", "以降"]) { return nil }
        let day = #"(?:今日|本日|明日|明後日|今週末|再来週末|来週末|今月末|来月末|月末|(?:(?:今週|再来週|来週)の?)?[月火水木金土日]曜日|今週|来週|(?:\d{4}年)?(?:\d{1,2}月)?\d{1,2}日)"#
        let time = #"(?:午前|午後)?\d{1,2}(?:時(?:半|\d{1,2}分)?|[:：]\d{2})"#
        let pattern = "(?:" + day + "(?:の?" + time + ")?|" + time + ")まで|(?:本日|今日|明日|今週|今月)中"
        guard let match = first(pattern, in: text),
              first(pattern, in: text.replacingOccurrences(of: match, with: "")) == nil else { return nil }
        return match
    }

    private static func numbers(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isNumber }).map { String($0) }.sorted()
    }

    /// Accept at most one model point per source, confined to this batch. Only the
    /// source can supply task metadata. Never promote a question or negative to a commitment.
    static func extract(_ sources: [Source], proposals: [Proposal] = []) -> [Item] {
        sources.compactMap { source in
            let original = source.japanese
            let rule = classify(original)
            let proposal = proposals.first { candidate in
                guard candidate.id == source.id, !candidate.text.isEmpty, candidate.text.count <= 100,
                      !candidate.text.contains("\n"), numbers(candidate.text) == numbers(original) else { return false }
                if let rule { return candidate.kind == rule }
                // A request or completed work needs independent evidence in the Japanese.
                return candidate.kind != .task && candidate.kind != .done
            }
            guard let kind = rule ?? proposal?.kind else { return nil }
            let translation = source.translation?.trimmingCharacters(in: .whitespacesAndNewlines)
            let excerpt = translation.flatMap { $0.isEmpty ? nil : $0 } ?? original
            let task = kind == .task
            return Item(source: source, kind: kind, text: proposal?.text ?? excerpt,
                        generated: proposal != nil, owner: task ? assignee(original) : nil,
                        deadline: task ? due(original) : nil)
        }
    }
}
