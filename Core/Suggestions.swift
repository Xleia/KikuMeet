import Foundation

enum Utterance: Equatable, Sendable { case statement, question, request }
enum ReplyKind: String, CaseIterable, Sendable { case confirm = "需要确认（优先）", yes = "肯定（仅事实成立时）", no = "否定／婉拒（仅事实成立时）" }
struct Reply: Identifiable, Equatable, Sendable {
    let id: String
    let kind: ReplyKind
    let japanese: String
    let reading: String
    let chinese: String
}
enum ReplyPolicy {
    static func classify(_ text: String) -> Utterance {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[。！？!?\s]+$"#, with: "", options: .regularExpression)
        let requests = ["いただけますか", "いただけますでしょうか", "いただけないでしょうか", "いただけませんか", "頂けますか", "頂けますでしょうか", "頂けませんか", "もらえますか", "もらえますでしょうか", "もらえないでしょうか", "お願いします", "ください", "お願いできますか", "お願いしてもよろしいですか", "お願いできますでしょうか", "いただけると助かります", "てもらえると助かります", "ていただけると幸いです"]
        if requests.contains(where: { s.hasSuffix($0) }) { return .request }
        let shortQuestions = ["進捗は", "進み具合は", "状況は", "残りは", "いつ頃", "あと何件", "何件残ってる", "大丈夫そう", "間に合いそう"]
        if shortQuestions.contains(s) { return .question }
        let questions = ["どうでしょう", "どうですかね", "ですかねえ", "ますでしょうか", "よろしいでしょうか", "でしょうか", "ですか", "ますか", "ませんか", "ましたか", "なのか", "ですかね", "ますかね", "可能ですか", "いかがでしょう"]
        if questions.contains(where: { s.hasSuffix($0) }) || text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("？") || text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?") { return .question }
        return .statement
    }
    static let bank: [Reply] = [
        .init(id: "c1", kind: .confirm, japanese: "状況を確認してから、回答させてください。", reading: "状況（じょうきょう）・確認（かくにん）・回答（かいとう）", chinese: "请允许我确认情况后再答复。"),
        .init(id: "c2", kind: .confirm, japanese: "対応可否を確認して、改めてご連絡します。", reading: "対応可否（たいおうかひ）・改めて（あらためて）・連絡（れんらく）", chinese: "我确认能否处理后再联系您。"),
        .init(id: "y1", kind: .yes, japanese: "はい、その認識で合っています。", reading: "認識（にんしき）・合って（あって）", chinese: "如果已经确认：是的，理解一致。"),
        .init(id: "y2", kind: .yes, japanese: "はい、対応可能です。", reading: "対応可能（たいおうかのう）", chinese: "仅确认可处理时：可以处理。"),
        .init(id: "n1", kind: .no, japanese: "申し訳ありませんが、現時点では難しいです。", reading: "申し訳（もうしわけ）・現時点（げんじてん）・難しい（むずかしい）", chinese: "如果确认有困难：抱歉，目前较难做到。"),
        .init(id: "n2", kind: .no, japanese: "いいえ、その認識とは異なります。", reading: "認識（にんしき）・異なります（ことなります）", chinese: "如果已确认理解有误：不，理解不一致。"),
        .init(id: "c3", kind: .confirm, japanese: "予定を確認の上、改めてご連絡します。", reading: "予定（よてい）・確認（かくにん）・上（うえ）・改めて（あらためて）・連絡（れんらく）", chinese: "确认安排后，我再联系您。"),
        .init(id: "y3", kind: .yes, japanese: "はい、再度確認します。", reading: "再度（さいど）・確認（かくにん）", chinese: "仅确认可以再次核实时：好的，我再确认一次。"),
        .init(id: "n3", kind: .no, japanese: "申し訳ありませんが、ご指定の時間での対応は難しいです。", reading: "申し訳（もうしわけ）・指定（してい）・時間（じかん）・対応（たいおう）・難しい（むずかしい）", chinese: "仅确认时间不合适时：抱歉，在指定时间内处理较困难。")
    ]
    static func fallback(for text: String) -> [Reply] {
        let type = classify(text)
        guard type != .statement else { return [] }
        if type == .request, text.contains("確認") { return ["c3", "y3", "n3"].compactMap { id in bank.first { $0.id == id } } }
        let action = type == .request || ["対応", "確認", "可能", "でき"].contains(where: { text.contains($0) })
        return (action ? ["c2", "y2", "n1"] : ["c1", "y1", "n2"]).compactMap { id in bank.first { $0.id == id } }
    }
    /// Constrained generation: accept only three known IDs, in the required conditional order.
    /// No arbitrary model-authored claims, deadlines, or readings reach the screen.
    static func validated(_ output: String, for text: String) -> [Reply]? {
        guard classify(text) != .statement else { return nil }
        let ids = output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard ids.count == 3 else { return nil }
        let result = ids.compactMap { id in bank.first { $0.id == id } }
        let defaultReplies = fallback(for: text)
        guard result.map(\.kind) == [.confirm, .yes, .no], defaultReplies.count == 3 else { return nil }
        // Confirm wording may vary, but conditional yes/no must fit the detected request type.
        guard result[1].id == defaultReplies[1].id, result[2].id == defaultReplies[2].id else { return nil }
        return result
    }
    static func choose(output: String?, for text: String) -> [Reply] {
        output.flatMap { validated($0, for: text) } ?? fallback(for: text)
    }
}
struct DemoLine: Sendable {
    let japanese: String
    let chinese: String
    static let lines = [
        Self(japanese: "影響調査はまだ終わっていません。", chinese: "影响调查还没结束。"),
        Self(japanese: "本日中に対応できそうでしょうか。", chinese: "今天之内有希望处理好吗？"),
        Self(japanese: "明日の午前中に、もう一度確認していただけますか。", chinese: "能请您明天上午再确认一次吗？")
    ]
}

/// A single explicit question/reply snapshot. It never follows a newer question.
struct ReplySnapshot: Equatable, Sendable {
    let rowID: UUID
    let question: String
    let replies: [Reply]
    let source: String
    init?(row: Segment, replies: [Reply], source: String) {
        guard ReplyPolicy.classify(row.japanese) != .statement, !replies.isEmpty else { return nil }
        rowID = row.id; question = row.japanese; self.replies = replies; self.source = source
    }
}
struct ReplyPin: Sendable {
    private(set) var snapshot: ReplySnapshot?
    mutating func pin(_ value: ReplySnapshot) { snapshot = value }
    mutating func clear() { snapshot = nil }
    // Keep the original question while it remains valid in this meeting; clear on correction or replacement.
    mutating func reconcile(_ transcript: Transcript) {
        if let snapshot, transcript.row(id: snapshot.rowID)?.japanese != snapshot.question { clear() }
    }
    func visible(current: ReplySnapshot?) -> ReplySnapshot? { snapshot ?? current }
}

/// Separate from final translation tokens: provisional text can be replaced or revoked.
struct PreviewToken: Equatable, Sendable {
    let session: UUID
    let revision: UUID
    let japanese: String
}
struct PreviewTranslation: Sendable {
    private(set) var token: PreviewToken?
    private(set) var chinese: String?
    private(set) var attempted = false
    @discardableResult mutating func revise(session: UUID, japanese: String) -> Bool {
        guard !japanese.isEmpty else { let changed = token != nil; clear(); return changed }
        guard token?.session != session || token?.japanese != japanese else { return false }
        token = .init(session: session, revision: UUID(), japanese: japanese)
        chinese = nil; attempted = false; return true
    }
    mutating func begin(_ candidate: PreviewToken) -> Bool {
        guard token == candidate, !attempted else { return false }
        attempted = true; return true
    }
    @discardableResult mutating func complete(_ candidate: PreviewToken, chinese: String) -> Bool {
        guard token == candidate, attempted, self.chinese == nil,
              !chinese.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        self.chinese = chinese; return true
    }
    mutating func clear() { token = nil; chinese = nil; attempted = false }
}

struct GlossaryEntry: Identifiable, Equatable, Codable, Sendable {
    let term: String
    let reading: String
    let meaning: String
    // Optional additions keep v0.2.2 data readable. Old entries are local-only.
    var aliases: String?
    var showInCaptions: Bool?
    var allowGeneration: Bool?
    var id: String { term }
    var synonyms: [String] {
        (aliases ?? "").components(separatedBy: CharacterSet(charactersIn: ",，、;；\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
enum ITGlossary {
    static let entries: [GlossaryEntry] = [
        .init(term: "影響調査", reading: "えいきょうちょうさ", meaning: "影响范围调查"),
        .init(term: "単体テスト", reading: "たんたいテスト", meaning: "单元测试"),
        .init(term: "結合テスト", reading: "けつごうテスト", meaning: "集成测试"),
        .init(term: "回帰テスト", reading: "かいきテスト", meaning: "回归测试"),
        .init(term: "疎通確認", reading: "そつうかくにん", meaning: "连通性确认"),
        .init(term: "切り分け", reading: "きりわけ", meaning: "问题隔离／定位"),
        .init(term: "横展開", reading: "よこてんかい", meaning: "同类问题排查／推广"),
        .init(term: "暫定対応", reading: "ざんていたいおう", meaning: "临时处理"),
        .init(term: "恒久対応", reading: "こうきゅうたいおう", meaning: "长期／根本性处理"),
        .init(term: "本番環境", reading: "ほんばんかんきょう", meaning: "生产环境"),
        .init(term: "検証環境", reading: "けんしょうかんきょう", meaning: "验证环境"),
        .init(term: "再現手順", reading: "さいげんてじゅん", meaning: "复现步骤"),
        .init(term: "原因究明", reading: "げんいんきゅうめい", meaning: "原因调查"),
        .init(term: "仕様変更", reading: "しようへんこう", meaning: "规格变更"),
        .init(term: "進捗", reading: "しんちょく", meaning: "进度"),
        .init(term: "改修", reading: "かいしゅう", meaning: "程序修改"),
        .init(term: "実装", reading: "じっそう", meaning: "实现"),
        .init(term: "着手", reading: "ちゃくしゅ", meaning: "着手开始"),
        .init(term: "手戻り", reading: "てもどり", meaning: "返工"),
        .init(term: "工数", reading: "こうすう", meaning: "工作量"),
        .init(term: "不具合", reading: "ふぐあい", meaning: "缺陷／异常"),
        .init(term: "障害", reading: "しょうがい", meaning: "故障"),
        .init(term: "差分", reading: "さぶん", meaning: "差异"),
        .init(term: "エビデンス", reading: "エビデンス", meaning: "测试证据"),
        .init(term: "デグレ", reading: "デグレ", meaning: "回归缺陷"),
        .init(term: "リリース", reading: "リリース", meaning: "发布"),
        .init(term: "マージ", reading: "マージ", meaning: "合并"),
        .init(term: "レビュー", reading: "レビュー", meaning: "审查")
    ]
    static func normalized(_ entry: GlossaryEntry) -> GlossaryEntry? {
        let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
        let reading = entry.reading.trimmingCharacters(in: .whitespacesAndNewlines)
        let meaning = entry.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.count <= 80, !meaning.isEmpty, meaning.count <= 240,
              reading.count <= 120, !term.contains(where: { $0.isNewline }) else { return nil }
        guard (entry.aliases ?? "").count <= 240 else { return nil }
        return .init(term: term, reading: reading, meaning: meaning, aliases: entry.aliases,
                     showInCaptions: entry.showInCaptions, allowGeneration: entry.allowGeneration)
    }
    static func sanitize(_ custom: [GlossaryEntry]) -> [GlossaryEntry] {
        var result: [GlossaryEntry] = []
        for item in custom {
            guard let entry = normalized(item) else { continue }
            if let index = result.firstIndex(where: { $0.term == entry.term }) { result[index] = entry }
            else if result.count < 100 { result.append(entry) }
        }
        return result
    }
    static func decode(_ data: Data) -> [GlossaryEntry] {
        sanitize((try? JSONDecoder().decode([GlossaryEntry].self, from: data)) ?? [])
    }
    static func encode(_ custom: [GlossaryEntry]) -> Data? {
        try? JSONEncoder().encode(sanitize(custom))
    }
    static func combined(custom: [GlossaryEntry]) -> [GlossaryEntry] {
        let local = sanitize(custom)
        let overrides = Set(local.map(\.term))
        return entries.filter { !overrides.contains($0.term) } + local
    }
    static func generationMatches(in input: String, custom: [GlossaryEntry], builtIns: Bool) -> [GlossaryEntry] {
        let local = sanitize(custom)
        let names = Set(local.map(\.term))
        let allowed = local.filter { $0.allowGeneration == true }
        let extra = builtIns ? entries.filter { !names.contains($0.term) } : []
        var claimed = Set<String>()
        var matches: [GlossaryEntry] = []
        for entry in allowed + extra {
            let variants = entry.meaning.components(separatedBy: "／") + entry.synonyms + [entry.term, entry.reading]
            let keys = variants.filter { !$0.isEmpty && input.localizedCaseInsensitiveContains($0) }
            guard !keys.isEmpty, keys.allSatisfy({ !claimed.contains($0.lowercased()) }) else { continue }
            claimed.formUnion(keys.map { $0.lowercased() })
            matches.append(entry)
            if matches.count == 12 { break }
        }
        return matches
    }

    static func matches(in japanese: String, limit: Int = 4, custom: [GlossaryEntry] = []) -> [GlossaryEntry] {
        guard limit > 0 else { return [] }
        // Ordered by appearance, with longer terms first at the same position.
        let hits = combined(custom: custom).compactMap { entry -> (GlossaryEntry, String.Index)? in
            guard entry.showInCaptions != false else { return nil }
            let start = ([entry.term] + entry.synonyms).compactMap {
                japanese.range(of: $0, options: .caseInsensitive)?.lowerBound
            }.min()
            return start.map { (entry, $0) }
        }.sorted { a, b in a.1 == b.1 ? a.0.term.count > b.0.term.count : a.1 < b.1 }
        return Array(hits.prefix(limit).map { $0.0 })
    }
}
