import Foundation

struct PreparationLine: Equatable, Sendable {
    let label: String
    let value: String
    var source: String { label + "：" + value }
}

struct MeetingPreparation: Equatable, Sendable {
    var kind = ""
    var background = ""
    var yesterday = ""
    var today = ""
    var issues = ""
    var estimate = ""

    private static func line(_ label: String, _ text: String) -> PreparationLine? {
        let value = text.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : PreparationLine(label: label, value: value)
    }
    var progress: [PreparationLine] {
        [Self.line("昨日完成", yesterday), Self.line("今日计划", today),
         Self.line("当前问题", issues), Self.line("预计完成", estimate)].compactMap { $0 }
    }
    var fields: [PreparationLine] {
        [Self.line("会议类型", kind), Self.line("会议背景", background)].compactMap { $0 } + progress
    }
    var topics: [PreparationLine] {
        progress.isEmpty ? [Self.line("会议背景", background)].compactMap { $0 } : progress
    }
    var summary: String { fields.map(\.source).joined(separator: "\n") }
    var valid: Bool { fields.allSatisfy { $0.value.count <= 300 } && kind.count <= 40 }
}

enum AnswerStance: String, CaseIterable, Sendable {
    case recommended = "推荐", yes = "肯定", no = "否定", pending = "待确认"
    var local: ReplyKind {
        switch self {
        case .yes: return .yes
        case .no: return .no
        case .recommended, .pending: return .confirm
        }
    }
}

struct MeetingQuestion: Equatable, Sendable {
    let id: UUID
    let revision: Int
    let text: String
    init(_ row: Segment) {
        id = row.id
        revision = row.revision
        text = row.japanese
    }
    func matches(_ row: Segment?) -> Bool {
        guard let row else { return false }
        return self == MeetingQuestion(row)
    }
}

// This value is never persisted or passed to the history / favorites store.
struct MeetingPermission: Equatable, Sendable {
    var background = false
    var captions = false
    var automatic = false
}

struct GenerationContext: Equatable, Sendable {
    static let counts = [1, 3, 5, 10]
    static func validCount(_ value: Int) -> Int { counts.contains(value) ? value : 5 }
    var preparation = ""
    var captions: [String] = []
    var terms: [String] = []
    var preferences = ""

    static func make(input: String, preparation: MeetingPreparation, grants: MeetingPermission,
                     recent: ArraySlice<Segment>, count: Int, custom: [GlossaryEntry],
                     builtIns: Bool, preferences: String) -> Self {
        let background = grants.background ? preparation.summary : ""
        let lines = grants.captions ? recent.suffix(validCount(count)).map(\.japanese) : []
        // Field labels like 今日计划 are UI text, never signals for term selection.
        let values = grants.background ? preparation.fields.map(\.value) : []
        let source = ([input] + values + lines).joined(separator: "\n")
        let terms = ITGlossary.generationMatches(in: source, custom: custom, builtIns: builtIns)
        return Self(preparation: background, captions: lines,
                    terms: terms.map { $0.meaning + " → " + $0.displayName },
                    preferences: String(preferences.prefix(300)).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var fields: [String: String] {
        var result: [String: String] = [:]
        if !preparation.isEmpty { result["会前信息"] = preparation }
        if !captions.isEmpty { result["定稿字幕"] = captions.joined(separator: "\n") }
        if !terms.isEmpty { result["术语"] = terms.joined(separator: "\n") }
        if !preferences.isEmpty { result["表达偏好"] = preferences }
        return result
    }
}

enum GenerationPurpose: Equatable, Sendable {
    case expression
    case report(Int)
    case directAnswer(String)
    case answer(AnswerStance, String)

    var instruction: String {
        switch self {
        case .expression:
            return "本人の入力を自然な発言にする。会議の発言に勝手に回答しない。"
        case .directAnswer:
            return "質問に対し本人が入力した意図だけを短く自然に言い換える。過去の発言は解釈の参考であり、依頼を本人の承諾と解釈しない。"
        case .report(let count):
            return """
            朝会の口頭報告。入力の各項目につき一行、順番通りに全\(count)行。番号、項目名、挨拶、空行は不要。
            昨日の実績、今日の予定、課題、完了見込みを区別。記入のない項目は補わず、未定を期限に変えない。
            """
        case .answer(let stance, _):
            return """
            質問に対して本人が話す回答を一案作る。本人の選択は「\(stance.rawValue)」。追加情報と明示的な立場を尊重する。
            「待确认」または「推荐」で根拠がなければ確認が必要と答える。相手の希望や依頼は合意・完了の証拠ではない。
            補足のない肯定・否定では立場だけを述べ、具体的な期限や実績は作らない。
            """
        }
    }
}

struct ReportDraft: Equatable, Sendable {
    let topics: [PreparationLine]
    let lines: [String]
    let local: Bool
    var text: String { lines.joined(separator: "\n") }

    init(topics: [PreparationLine], output: String, local: Bool) throws {
        if !local { try RelayPayload.checkConflict(output) }
        let lines = output.split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !topics.isEmpty, topics.count == lines.count, lines.allSatisfy({ line in
            guard !line.isEmpty else { return false }
            if local { return true }
            guard let end = line.last else { return false }
            return "。！？!?」".contains(end) && line.unicodeScalars.contains { (0x3041...0x30ff).contains($0.value) }
        }) else { throw ExpressionFailure.invalid }
        self.topics = topics
        self.lines = lines
        self.local = local
    }
}
