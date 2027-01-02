import Foundation

/// Indices always refer to the original caption, never model-authored text.
struct QuoteAnalysis: Equatable, Sendable {
    let sentences: [String]
    private(set) var targets: [Int]
    private(set) var selected: Set<Int>
    let ambiguous: [Int]

    init(text: String, prior: [String]) {
        let parts = Self.split(text)
        var topic = prior.suffix(2).joined(separator: " ")
        var matches = [Int](), uncertain = [Int]()
        for (index, sentence) in parts.enumerated() {
            let stem = sentence.trimmingCharacters(in: CharacterSet(charactersIn: "。！？!?、 \n"))
            if ["お疲れ様です", "お疲れさまです", "ありがとうございます", "おはようございます",
                "こんにちは", "よろしくお願いします", "よろしくお願いいたします"].contains(stem) { continue }
            if ["別件", "話は変わ", "ところで", "次の議題"].contains(where: stem.hasPrefix) {
                topic = ""
            }
            let followUp = Self.isFollowUp(stem, after: topic)
            let request = ["お願いいたします", "お願い致します", "くださいませんか", "頂けると助かります",
                "てもらえると嬉しいです", "てほしいです", "てほしいのですが"].contains(where: stem.hasSuffix)
            if followUp || request || ReplyPolicy.classify(sentence) != .statement {
                matches.append(index)
            } else if !stem.isEmpty {
                uncertain.append(index)
            }
            topic = String((topic + " " + stem).suffix(300))
        }
        sentences = parts
        targets = matches
        selected = Set(matches)
        ambiguous = uncertain
    }

    private static func isFollowUp(_ stem: String, after topic: String) -> Bool {
        guard !topic.isEmpty else { return false }
        if ["いつまで", "いつ頃まで", "担当は", "期限は", "納期は", "その後は"].contains(stem) {
            return ["調査", "作業", "対応", "開発", "修正", "確認", "テスト", "案件", "予定", "リリース", "進捗"]
                .contains(where: topic.contains)
        }
        if ["原因は", "影響は", "対策は"].contains(stem) {
            return ["障害", "不具合", "問題", "エラー", "失敗", "遅れ", "遅延"].contains(where: topic.contains)
        }
        return ["どちら", "他には", "ほかには"].contains(stem)
    }

    // Keep questions inside reported speech together with their attribution.
    private static func split(_ text: String) -> [String] {
        var result = [String](), current = "", depth = 0
        for character in text {
            if "「『（“".contains(character) { depth += 1 }
            if "」』）”".contains(character) { depth = max(0, depth - 1) }
            if depth == 0 && (character.isNewline || "。！？!?".contains(character)) {
                if !character.isNewline { current.append(character) }
                let part = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !part.isEmpty {
                    if part.allSatisfy({ "。！？!?".contains($0) }), !result.isEmpty {
                        result[result.count - 1] += part
                    } else { result.append(part) }
                }
                current = ""
            } else { current.append(character) }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }

    /// An unpunctuated ASR fragment must not run into the next question.
    static func paragraph(_ lines: [String]) -> String {
        var text = ""
        for line in lines {
            if let last = text.last, !"。！？!?、，".contains(last) { text += "。" }
            text += line.replacingOccurrences(of: "\n", with: " ")
        }
        return text
    }

    var previewIndices: [Int] {
        guard !targets.isEmpty else { return Array(sentences.indices) }
        var included = Set(targets)
        for target in targets {
            // ASR sometimes cuts the addressee or a qualifying clause at a pause.
            var index = target
            while index > 0 {
                let stem = sentences[index - 1].trimmingCharacters(in: CharacterSet(charactersIn: "。 、"))
                guard ["さん", "様", "までに", "なら", "場合は", "なければ", "れば", "限り", "について"]
                    .contains(where: stem.hasSuffix) else { break }
                index -= 1
                included.insert(index)
            }
        }
        return included.sorted()
    }

    var preview: String { Self.paragraph(previewIndices.map { sentences[$0] }) }

    /// Only an explicit narrowing changes the existing full-caption generation path.
    var focus: String? {
        guard selected.count < targets.count else { return nil }
        return Self.paragraph(targets.filter { selected.contains($0) }.map { sentences[$0] })
    }

    mutating func toggle(_ index: Int) {
        guard targets.contains(index) else { return }
        if selected.contains(index) {
            if selected.count > 1 { selected.remove(index) }
        } else { selected.insert(index) }
    }

    mutating func includeModelMatches(_ output: String) {
        guard output.utf8.count <= 256,
              let ids = try? JSONDecoder().decode([Int].self, from: Data(output.utf8)),
              !ids.isEmpty, ids.allSatisfy({ ambiguous.contains($0) }),
              selected.count == targets.count else { return }
        targets = Set(targets).union(ids).sorted()
        selected = Set(targets)
    }

    /// Never put a merged translation under a single, unrelated question.
    func alignedTranslation(_ text: String) -> [String]? {
        let lines = Self.split(text)
        return lines.count == sentences.count ? lines : nil
    }
}
