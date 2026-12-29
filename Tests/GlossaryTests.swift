import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class GlossaryTests: XCTestCase {
    func testWholeCatalogInBothDirectionsAndExamples() throws {
        XCTAssertEqual(ITGlossary.entries.count, 600)
        XCTAssertEqual(ITGlossary.categories.count, 11)
        for item in ITGlossary.entries {
            XCTAssertEqual(ITGlossary.matches(in: item.term), [item], item.term)
            for meaning in item.meaning.components(separatedBy: "／") + item.synonyms {
                XCTAssertEqual(ITGlossary.generationMatches(in: meaning, custom: [], builtIns: true), [item], meaning)
            }
            let example = try XCTUnwrap(item.example)
            XCTAssertTrue(ITGlossary.matches(in: example, limit: 12).contains(item), example)
        }
    }

    func testSearchByKanaAliasCategoryAndWidth() {
        for key in ["ｕｔ", "单测", "たんたいてすと", "タンタイテスト", "単体ﾃｽﾄ"] {
            let result = ITGlossary.search(key, category: "测试与质量", custom: [])
            XCTAssertTrue(result.builtIns.contains { $0.term == "単体テスト" }, key)
        }
        XCTAssertTrue(ITGlossary.search("单元测试", category: "数据库与数据", custom: []).builtIns.isEmpty)
        XCTAssertEqual(ITGlossary.search("テスト", custom: []).builtIns.first?.term, "テスト")
        XCTAssertEqual(ITGlossary.matches(in: "ＡＰＩ連携とﾃﾞｸﾞﾚ、たんたいてすと").map(\.term),
                       ["API連携", "デグレ", "単体テスト"])
    }

    func testBoundariesLongestMatchAndDistinctOccurrences() {
        for text in ["rapid", "apiClient", "unit_test", "output", "DB2", "MySQL", "プレビュー", "カタログ", "コンテスト", "何をしようか"] {
            XCTAssertTrue(ITGlossary.matches(in: text).isEmpty, text)
        }
        let text = "API仕様書、API仕様書とAPI、結合テスト環境、テスト、ログイン"
        XCTAssertEqual(ITGlossary.matches(in: text).map(\.term), ["API仕様書", "API", "結合試験環境", "テスト"])
        XCTAssertEqual(ITGlossary.matches(in: "UTとAPIのSQL").map(\.term), ["単体テスト", "API", "SQL"])
        XCTAssertEqual(ITGlossary.matches(in: "未着手と非同期処理").map(\.term), ["未着手", "非同期処理"])
    }

    func testLegacyOptOutMasksShorterBuiltInsAndAliases() throws {
        let old = Data(#"[{"term":"単体テスト","reading":"たんたい","meaning":"项目单测"}]"#.utf8)
        var custom = try XCTUnwrap(ITGlossary.decode(old).first)
        XCTAssertNil(custom.allowGeneration)
        XCTAssertEqual(ITGlossary.matches(in: "単体テスト", custom: [custom]), [custom])
        for value in ["単体テスト", "项目单测", "UT", "单元测试"] {
            XCTAssertTrue(ITGlossary.generationMatches(in: value, custom: [custom], builtIns: true).isEmpty, value)
        }
        custom.allowGeneration = true
        custom.showInCaptions = false
        custom.aliases = "UT、项目单测"
        XCTAssertTrue(ITGlossary.matches(in: "単体テスト", custom: [custom]).isEmpty)
        XCTAssertEqual(ITGlossary.generationMatches(in: "UT", custom: [custom], builtIns: false), [custom])
        XCTAssertEqual(ITGlossary.matches(in: "単体テスト").first?.meaning, "单元测试")
    }

    func testCustomPriorityDoesNotDisplaceEarlierCaptionResults() {
        let term = GlossaryEntry(term: "社内用語", reading: "", meaning: "内部称呼", aliases: "PR", allowGeneration: true)
        let text = "API、DB、SQL、UT、PR"
        XCTAssertEqual(ITGlossary.matches(in: text, custom: [term]).map(\.term),
                       ["API", "データベース", "SQL", "単体テスト"])
        let generated = ITGlossary.generationMatches(in: text, custom: [term], builtIns: true)
        XCTAssertEqual(generated.first, term)
        XCTAssertFalse(generated.contains { $0.term == "プルリクエスト" })
        let many = ITGlossary.entries.prefix(25).map(\.term).joined(separator: "、")
        XCTAssertEqual(ITGlossary.generationMatches(in: many, custom: [], builtIns: true).count, 12)
        XCTAssertTrue(ITGlossary.generationMatches(in: many, custom: [], builtIns: false).isEmpty)
    }

    func testNormalizedOverridesAndCustomStorageRemainIndependent() throws {
        let term = GlossaryEntry(term: "ａｐｉ", reading: "えーぴーあい", meaning: "本地释义")
        XCTAssertEqual(ITGlossary.matches(in: "API", custom: [term]), [term])
        let results = ITGlossary.search("api", custom: [term])
        XCTAssertEqual(results.custom, [term])
        XCTAssertFalse(results.builtIns.contains { $0.term == "API" })
        XCTAssertEqual(ITGlossary.search("", category: "接口与网络", custom: [term]).custom, [term])
        XCTAssertTrue(ITGlossary.search("", category: "程序开发", custom: [term]).custom.isEmpty)
        let builtin = try XCTUnwrap(ITGlossary.entries.first)
        let saved = try XCTUnwrap(ITGlossary.encode([builtin]))
        let decoded = try XCTUnwrap(ITGlossary.decode(saved).first)
        XCTAssertNil(decoded.category)
        XCTAssertNil(decoded.example)
        XCTAssertNil(decoded.allowGeneration)
    }

    func testOnlyMatchedAuthorizedFieldsEnterPayload() throws {
        let row = Segment(id: UUID(), span: .init(start: 0, end: 1), japanese: "本番環境", revision: 0)
        let prep = MeetingPreparation(background: "死锁", today: "请联系")
        func context(_ grants: MeetingPermission) -> GenerationContext {
            .make(input: "单测", preparation: prep, grants: grants, recent: [row][...],
                  count: 5, custom: [], builtIns: true, preferences: "")
        }
        let limited = context(.init())
        XCTAssertEqual(limited.terms, ["单元测试 → 単体テスト（たんたいテスト）"])
        let allowed = context(.init(background: true, captions: true))
        XCTAssertEqual(allowed.terms.count, 3)
        XCTAssertFalse(allowed.terms.joined().contains("本日の予定"))
        let request = ExpressionRequest(input: "单测", style: .natural, previous: nil, edit: nil, context: limited)
        for api in [WireAPI.chat, .responses] {
            let body = String(decoding: try RelayPayload.encode(request, model: "fixture", api: api), as: UTF8.self)
            XCTAssertTrue(body.contains("単体テスト"))
            for forbidden in ["本番環境", "死锁", "デッドロック", "单体测试", "测试与质量", "単体テストを進めています。"] {
                XCTAssertFalse(body.contains(forbidden))
            }
        }
    }

    func testReadingSpansRespectExactOriginalAndCustomKana() {
        let input = "🎧 疎通確認とAPI、单测、APIClient"
        let local = GlossaryEntry(term: "API", reading: "えーぴーあい", meaning: "接口")
        let spans = ITGlossary.readings(in: input, custom: [local])
        XCTAssertEqual(spans.map { String(input[$0.0]) }, ["疎通確認", "API"])
        XCTAssertEqual(spans.map { $0.1 }, ["そつうかくにん", "えーぴーあい"])
        let compound = "🎧 API仕様書"
        let preferred = GlossaryEntry(term: "仕様書", reading: "しようがき", meaning: "本地读音")
        let nested = ITGlossary.readings(in: compound, custom: [preferred])
        XCTAssertEqual(nested.last.map { String(compound[$0.0]) }, "仕様書")
        XCTAssertEqual(nested.last?.1, "しようがき")
    }
}
