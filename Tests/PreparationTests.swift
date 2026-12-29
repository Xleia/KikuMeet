import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class PreparationTests: XCTestCase {
    private func rows(_ count: Int) -> [Segment] {
        (1...count).map { n in
            Segment(id: UUID(), span: AudioSpan(start: Int64(n), end: Int64(n+1)),
                    japanese: "行\(n)", revision: 1)
        }
    }
    func testShortQuestionsAndIndirectRequests() {
        XCTAssertEqual(ReplyPolicy.classify("進捗は？"), .question)
        XCTAssertEqual(ReplyPolicy.classify("あと何件"), .question)
        XCTAssertEqual(ReplyPolicy.classify("共有していただけると助かります。"), .request)
        XCTAssertEqual(ReplyPolicy.classify("進捗は順調です。"), .statement)
        XCTAssertEqual(ReplyPolicy.classify("間に合いそうにありません。"), .statement)
    }

    func testSkipBlankAndKeepUncertainty() {
        XCTAssertTrue(MeetingPreparation().fields.isEmpty)
        XCTAssertTrue(MeetingPreparation(kind: "每日朝会").topics.isEmpty)
        let input = MeetingPreparation(kind: "每日朝会", background: "登录测试", yesterday: "  \n ",
                                       today: "测试\n整理证据", estimate: "未定")
        XCTAssertEqual(input.topics.map(\.source), ["今日计划：测试 整理证据", "预计完成：未定"])
        XCTAssertFalse(input.summary.contains("昨日完成"))
        XCTAssertEqual(MeetingPreparation(background: "背景").topics.map(\.value), ["背景"])
        XCTAssertFalse(MeetingPreparation(issues: String(repeating: "问", count: 301)).valid)
    }
    func testValidateOneSpokenLinePerTopic() throws {
        let topics = MeetingPreparation(yesterday: "修改", today: "测试").topics
        let good = "修正しました。\nテストする予定です。"
        let result = try ReportDraft(topics: topics, output: good, local: false)
        XCTAssertEqual(result.lines.count, 2)
        XCTAssertEqual(result.text, good)
        XCTAssertThrowsError(try ReportDraft(topics: topics, output: "修正しました。\n 要確認。", local: false)) {
            XCTAssertEqual($0 as? ExpressionFailure, .clarify)
        }
        for bad in ["修正しました。", good + "\n以上です。", "修正しました。\nテストする", "   \n "] {
            XCTAssertThrowsError(try ReportDraft(topics: topics, output: bad, local: false))
        }
    }
    func testAuthorizationIsIndependentAndLimitsAreExact() {
        let rows = rows(12)
        func make(_ permission: MeetingPermission, _ count: Int) -> GenerationContext {
            .make(input: "输入", preparation: MeetingPreparation(background: "测试计划"),
                  grants: permission, recent: rows[...], count: count, custom: [], builtIns: false, preferences: "")
        }
        XCTAssertTrue(make(MeetingPermission(), 5).fields.isEmpty)
        XCTAssertTrue(make(MeetingPermission(automatic: true), 5).fields.isEmpty)
        let background = make(MeetingPermission(background: true), 5)
        XCTAssertEqual(background.preparation, "会议背景：测试计划")
        XCTAssertTrue(background.captions.isEmpty)
        for n in [1, 3, 5, 10, 99] {
            let info = make(MeetingPermission(captions: true), n)
            XCTAssertTrue(info.preparation.isEmpty)
            XCTAssertEqual(info.captions, rows.suffix(n == 99 ? 5 : n).map(\.japanese))
        }
    }
    func testLegacyTermsStayLocalAndIndependent() throws {
        let data = Data(#"[{"term":"単体テスト","reading":"たんたい","meaning":"单测"}]"#.utf8)
        let legacy = try XCTUnwrap(ITGlossary.decode(data).first)
        XCTAssertEqual(ITGlossary.matches(in: "単体テスト", custom: [legacy]), [legacy])
        XCTAssertTrue(ITGlossary.generationMatches(in: "单测", custom: [legacy], builtIns: true).isEmpty)
        var term = legacy
        term.aliases = "单元测试、单体测试"
        term.showInCaptions = false
        term.allowGeneration = true
        XCTAssertTrue(ITGlossary.matches(in: "単体テスト", custom: [term]).isEmpty)
        XCTAssertEqual(ITGlossary.generationMatches(in: "单体测试", custom: [term], builtIns: false), [term])
        XCTAssertEqual(ITGlossary.decode(try XCTUnwrap(ITGlossary.encode([term]))), [term])
    }
    func testOnlyMatchingAuthorizedTermsAndNoCaptionsInPayload() throws {
        let term = GlossaryEntry(term: "検証", reading: "けんしょう", meaning: "验证",
                                 aliases: "单元测试", allowGeneration: true)
        let unused = GlossaryEntry(term: "未使用語", reading: "", meaning: "未使用词", allowGeneration: true)
        let ctx = GenerationContext.make(input: "单元测试", preparation: .init(background: "不要外发"),
                                         grants: .init(), recent: rows(3)[...], count: 5, custom: [term, unused],
                                         builtIns: true, preferences: "用短句")
        XCTAssertEqual(ctx.terms, ["验证 → 検証（けんしょう）"])
        let request = ExpressionRequest(input: "单元测试", style: .natural, previous: nil, edit: nil, context: ctx)
        for api in [WireAPI.chat, .responses] {
            let body = String(decoding: try RelayPayload.encode(request, model: "fixture", api: api), as: UTF8.self)
            XCTAssertTrue(body.contains("けんしょう"))
            XCTAssertTrue(body.contains("用短句"))
            for text in ["不要外发", "行1", "未使用語", "単体テスト"] { XCTAssertFalse(body.contains(text)) }
        }
    }
    func testConflictAsksForClarificationInsteadOfSpeaking() {
        let data = Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"要確認。"}}]}"#.utf8)
        let mixed = Data(#"{"choices":[{"finish_reason":"stop","message":{"content":"明日対応します。\n要確認。"}}]}"#.utf8)
        XCTAssertThrowsError(try RelayPayload.decode(mixed, api: .chat)) {
            XCTAssertEqual($0 as? ExpressionFailure, .clarify)
        }
        XCTAssertThrowsError(try RelayPayload.decode(data, api: .chat)) {
            XCTAssertEqual($0 as? ExpressionFailure, .clarify)
        }
    }
}
