import Foundation

enum CaptionLanguageRules {
    // Do not start a speculative translation while a number, request or negation is still forming.
    static func previewDelayMS(_ text: String) -> Int {
        if let last = text.last, "。！？!?".contains(last) { return 240 }
        if text.last?.isNumber == true ||
            ["まで", "ませ", "ないで", "しな", "では", "してくださいま", "ですが", "、"].contains(where: { text.hasSuffix($0) }) {
            return 560
        }
        return 350
    }

    static func continues(_ previous: String, with next: String) -> Bool {
        guard !["別件", "次に", "ところで", "話は変わ", "はい、", "いいえ、"].contains(where: { next.hasPrefix($0) }),
              !next.contains("："), !next.contains(": "), !next.contains("さん、") else { return false }
        return ["、", "までに", "について", "の件で", "に関して", "ですが", "のため", "ので"].contains { previous.hasSuffix($0) }
    }

    // Never rewrite the Japanese evidence. Trim only unambiguous introductory fillers.
    static func translationInput(_ japanese: String) -> String {
        for filler in ["えーっと、", "ええと、", "えっと、", "えーと、"] where japanese.hasPrefix(filler) {
            let rest = String(japanese.dropFirst(filler.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { return rest }
        }
        return japanese
    }
}

struct CaptionSuggestion: Identifiable, Equatable, Sendable {
    let heard: String
    let replacement: String
    let meaning: String
    let preview: String
    var id: String { preview }
}

enum CaptionSuggestions {
    private static let priority = ["リリース", "単体テスト", "結合テスト", "本番環境", "検証環境",
        "障害対応", "デプロイ", "要件定義", "進捗", "仕様変更", "コードレビュー", "ロールバック",
        "不具合", "プルリクエスト", "リリース判定", "リリース手順", "再現手順", "影響範囲"]
    private static func allowed(_ custom: [GlossaryEntry]) -> [GlossaryEntry] {
        let groups = ITGlossary.search("", custom: custom)
        return (groups.custom + groups.builtIns).filter { $0.showInCaptions != false }
    }

    static func hints(custom: [GlossaryEntry]) -> [String] {
        let entries = allowed(custom)
        let selected = Set(priority.map(ITGlossary.key))
        return entries.lazy.filter { $0.term.count <= 16 && ($0.category == nil || selected.contains(ITGlossary.key($0.term))) }
            .prefix(100).map(\.term)
    }

    static func find(in text: String, custom: [GlossaryEntry]) -> [CaptionSuggestion] {
        let entries = allowed(custom)
        var hits = [CaptionSuggestion]()
        func offer(_ heard: String, _ entry: GlossaryEntry) {
            guard !heard.isEmpty, heard != entry.term else { return }
            var start = text.startIndex
            while hits.count < 3, start < text.endIndex,
                  let range = text.range(of: heard, options: .literal, range: start..<text.endIndex) {
                let preview = text.replacingCharacters(in: range, with: entry.term)
                if !hits.contains(where: { $0.preview == preview }) {
                    hits.append(.init(heard: heard, replacement: entry.term, meaning: entry.meaning, preview: preview))
                }
                start = range.upperBound
            }
        }
        let financial = ["預金", "金利", "融資", "銀行", "借入", "ローン", "債券", "年率", "％", "%"].contains { text.contains($0) }
        if !financial, ["システム", "本番", "アプリ", "バージョン", "デプロイ", "ソフトウェア"].contains(where: { text.contains($0) }),
           let release = entries.first(where: { $0.term == "リリース" }) {
            offer("利率", release)
            offer("リリス", release)
        }
        if text.contains("テスト"), let unit = entries.first(where: { $0.term == "単体テスト" }) {
            offer("団体テスト", unit)
        }
        // Prefer exact aliases and readings to approximate loanword matches.
        for entry in entries where hits.count < 3 {
            for form in [entry.reading] + entry.synonyms where form.count >= 3 {
                if form.unicodeScalars.contains(where: { !$0.isASCII }) { offer(form, entry) }
            }
        }
        let words = text.split { !("ァ"..."ヿ").contains($0) }.filter { (4...18).contains($0.count) }
        let known = Set(entries.map { ITGlossary.key($0.term) })
        for word in words where hits.count < 3 {
            let key = ITGlossary.key(String(word))
            guard !known.contains(key) else { continue }
            for entry in entries where hits.count < 3 && entry.term.count >= 4 {
                let reading = ITGlossary.key(entry.reading.isEmpty ? entry.term : entry.reading)
                if key.first == reading.first && oneEdit(key, reading) { offer(String(word), entry) }
            }
        }
        return hits
    }

    private static func oneEdit(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs), b = Array(rhs)
        guard abs(a.count - b.count) <= 1, a != b else { return false }
        var i = 0, j = 0, changed = false
        while i < a.count && j < b.count {
            if a[i] == b[j] { i += 1; j += 1; continue }
            if changed { return false }
            changed = true
            if a.count >= b.count { i += 1 }
            if b.count >= a.count { j += 1 }
        }
        return !changed || (i == a.count && j == b.count)
    }
}
