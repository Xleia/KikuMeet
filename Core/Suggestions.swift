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
