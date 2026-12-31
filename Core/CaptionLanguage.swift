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

    // Polish the device translation only where the Japanese actually says the term.
    // Do not "repair" a misheard rate, a missing time or a person's name in Chinese.
    static func naturalChinese(_ output: String, source: String) -> String {
        var result = output
        func replace(_ literal: String, _ replacement: String) {
            result = result.replacingOccurrences(of: literal, with: replacement)
        }
        if source.contains("単体テスト") { replace("单体测试", "单元测试") }
        if source.contains("登録画面") { replace("注册画面", "注册页面") }
        if source.contains("申請システム"), !source.contains("要求システム") {
            replace("请求系统", "申请系统")
        }
        if source.contains("調査の途中経過") {
            for phrase in ["调查途中的经过", "调查的途中经过", "调查的中间经过", "调查的中途经过"] {
                replace(phrase, "调查进展")
            }
        }
        if source.contains("リリース"), !source.contains("解放"), !source.contains("放出"),
           !["メモリ", "ロック", "リソース", "接続", "資源", "解散", "魚", "釣り"].contains(where: { source.contains($0) }) {
            for subject in ["系统", "软件", "应用程序", "应用", "版本"] {
                replace(subject + "的释放", subject + "的发布")
                replace("释放" + subject, "发布" + subject)
            }
            if source.contains("リリースしません") {
                replace("暂时不释放", "暂不发布")
                replace("还不释放", "暂不发布")
                replace("不会释放", "不会发布")
            }
        }
        return result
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
    private static func allowed(_ custom: [GlossaryEntry]) -> [GlossaryEntry] {
        let groups = ITGlossary.search("", custom: custom)
        return (groups.custom + groups.builtIns).filter { $0.showInCaptions != false }
    }

    static func find(in text: String, custom: [GlossaryEntry], alternatives: [String] = [],
                     context: String = "") -> [CaptionSuggestion] {
        guard !text.isEmpty else { return [] }
        let entries = allowed(custom)
        var hits = [CaptionSuggestion]()
        let financial = ["預金", "金利", "融資", "銀行", "借入", "ローン", "債券", "年率", "利息", "利回り", "％", "%"].contains { text.contains($0) }
        func offer(_ heard: String, _ entry: GlossaryEntry) {
            guard !heard.isEmpty, heard != entry.term else { return }
            if financial && entry.term == "リリース" { return }
            var start = text.startIndex
            while hits.count < 3, start < text.endIndex,
                  let range = text.range(of: heard, options: .literal, range: start..<text.endIndex) {
                start = range.upperBound
                if heard == "よりス" && !(text[..<range.lowerBound].hasSuffix("の") &&
                    text[range.upperBound...].hasPrefix("について")) { continue }
                if heard == "3体テスト", text[..<range.lowerBound].last?.isNumber == true { continue }
                let preview = text.replacingCharacters(in: range, with: entry.term)
                if !hits.contains(where: { $0.preview == preview }) {
                    hits.append(.init(heard: heard, replacement: entry.term, meaning: entry.meaning, preview: preview))
                }
            }
        }
        let software = ["システム", "本番", "アプリ", "バージョン", "デプロイ", "ソフトウェア"].contains { text.contains($0) }
        let evidence = text + "\n" + context
        let application = ["申請", "承認", "登録画面", "保存ボタン"].contains { evidence.contains($0) }
        let migration = ["切り替え", "移行", "現行システム", "旧システム"].contains { evidence.contains($0) }
        let releaseWords = ["利率", "リ率", "リリス", "リリーク", "よりス"]
        if !financial, software,
           let release = entries.first(where: { $0.term == "リリース" }) {
            for word in releaseWords { offer(word, release) }
        }
        let releaseContext = (releaseWords + ["リリース", "デプロイ"]).contains { text.contains($0) }
        if !financial && (releaseContext || application || migration) {
            // A misheard しんせい is ambiguous. Only the user can pick a meaning.
            let request = custom.last(where: { $0.term == "申請システム" }) ??
                GlossaryEntry(term: "申請システム", reading: "しんせいシステム", meaning: "申请系统")
            let order = migration && !application ? ["新システム", request.term] : [request.term, "新システム"]
            for term in order {
                guard let entry = term == request.term ? request : entries.first(where: { $0.term == term }),
                      entry.showInCaptions != false else { continue }
                for word in ["浸水システム", "神水システム", "人生システム", "人経システム", "修正システム"] {
                    offer(word, entry)
                }
            }
        }
        if let unit = entries.first(where: { $0.term == "単体テスト" }) {
            offer("団体テスト", unit)
            if ["修正", "登録画面", "結合テスト", "実装", "コード"].contains(where: { evidence.contains($0) }) {
                offer("単体セット", unit)
                offer("3体テスト", unit)
            }
        }
        // Use an alternative only if it changes one localized term. Never offer a
        // whole different hypothesis that also rewrites a name, number or deadline.
        for alternative in alternatives.prefix(4) where hits.count < 3 && alternative != text {
            for entry in entries where hits.count < 3 && (2...24).contains(entry.term.count) {
                guard !(entry.term == "リリース" && (financial || (!software && text.contains("利率")))),
                      let range = alternative.range(of: entry.term, options: .literal) else { continue }
                let before = alternative[..<range.lowerBound], after = alternative[range.upperBound...]
                guard text.hasPrefix(before), text.hasSuffix(after),
                      text.count > before.count + after.count else { continue }
                let heard = String(text.dropFirst(before.count).dropLast(after.count))
                guard (2...24).contains(heard.count), heard != entry.term,
                      !heard.contains(where: { $0.isNumber || $0.isWhitespace || $0.isPunctuation }),
                      !entry.term.contains(where: { $0.isNumber }),
                      !["さん","ません","ない","まで","です","ます"].contains(where: { heard.contains($0) }),
                      !hits.contains(where: { $0.preview == alternative }) else { continue }
                hits.append(.init(heard: heard, replacement: entry.term, meaning: entry.meaning, preview: alternative))
            }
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
