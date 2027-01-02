import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

private let sampleChoices = """
[{"zh":"已经确定","ja":"決まりました。"},{"zh":"还没有定","ja":"まだ決まっていません。"},{"zh":"我先确认","ja":"まず確認します。"}]
"""

private func sampleTranscript() -> Transcript {
    var rows = Transcript()
    let id = rows.begin()
    for n in 0..<8 {
        let start = Int64(n) * 1_000_000
        _ = rows.accept(.init(session: id, span: .init(start: start, end: start + 900_000),
                              text: "議題\(n)", final: true))
    }
    return rows
}

final class LiveCommunicationTests: XCTestCase {
    func testQuoteShowsEveryRequestAndQuestionInOneParagraph() {
        let text = "お疲れ様です。調査の進捗を教えてください。いつ完了しますか？よろしくお願いします。"
        let analysis = QuoteAnalysis(text: text, prior: [])
        XCTAssertEqual(analysis.sentences.joined(), text)
        XCTAssertEqual(analysis.targets, [1, 2])
        XCTAssertEqual(analysis.preview, "調査の進捗を教えてください。いつ完了しますか？")
        XCTAssertEqual(analysis.alignedTranslation("辛苦了。请说一下调查进展。什么时候能完成？拜托了。")?[2], "什么时候能完成？")
        XCTAssertNil(analysis.alignedTranslation("辛苦了。请说一下进展和完成时间。"))
        let lines = QuoteAnalysis(text: "状況は\nいつ終わりますか\nテストは完了しました。", prior: [])
        XCTAssertEqual(lines.preview, "状況は。いつ終わりますか")
    }

    func testQuoteKeepsQualificationsAndIgnoresReportedQuestions() {
        let text = "「今日ですか？」と聞かれました。田中さん。明日の17時までに。まだ公開しないでください。"
        let analysis = QuoteAnalysis(text: text, prior: [])
        XCTAssertEqual(analysis.targets, [3])
        XCTAssertEqual(analysis.preview, "田中さん。明日の17時までに。まだ公開しないでください。")
        let ambiguous = "お疲れ様です。確認中です。"
        XCTAssertEqual(QuoteAnalysis(text: ambiguous, prior: []).preview, ambiguous)
    }

    func testEllipticalQuestionsRequireRelevantContext() {
        let line = "ありがとうございます。原因は。"
        XCTAssertEqual(QuoteAnalysis(text: line, prior: ["障害が起きました。"]).preview, "原因は。")
        XCTAssertEqual(QuoteAnalysis(text: line, prior: ["今日は晴れです。"]).preview, line)
        let next = QuoteAnalysis(text: "別件です。原因は。", prior: ["障害が起きました。"])
        XCTAssertTrue(next.targets.isEmpty)
        let deadline = QuoteAnalysis(text: "いつまで。", prior: ["テストの予定です。"])
        XCTAssertEqual(deadline.targets, [0])
    }

    func testModelCanOnlyAddUncertainOriginalIndices() {
        var quote = QuoteAnalysis(text: "お疲れ様です。資料を拝見できればと。進捗は？", prior: [])
        XCTAssertEqual(quote.ambiguous, [1])
        for invalid in ["[0]", "[1,5]", "[-1]", "1", "[]", "書き換えた文章"] {
            quote.includeModelMatches(invalid)
            XCTAssertEqual(quote.targets, [2])
        }
        quote.includeModelMatches("[1,1]")
        XCTAssertEqual(quote.targets, [1,2])
        XCTAssertEqual(quote.preview, "資料を拝見できればと。進捗は？")
    }

    func testNarrowingFocusKeepsAllQuestionsVisibleAndOneSelected() {
        var quote = QuoteAnalysis(text: "進捗は？いつ終わりますか？", prior: [])
        XCTAssertNil(quote.focus)
        quote.toggle(0)
        quote.toggle(1)
        quote.toggle(9)
        XCTAssertEqual(quote.focus, "いつ終わりますか？")
        XCTAssertEqual(quote.preview, "進捗は？いつ終わりますか？")
        quote.toggle(0)
        XCTAssertNil(quote.focus)
    }

    func testQuoteLayoutOnlyGrowsVerticallyInPortrait() {
        for side in [true, false] {
            let normal = MeetingLayoutPolicy.captionShare(side: side, expanded: false, quoting: true)
            let full = MeetingLayoutPolicy.captionShare(side: side, expanded: false, quoting: true, fullQuote: true)
            if side { XCTAssertEqual(normal, full) }
            else { XCTAssertLessThan(full, normal) }
            XCTAssertEqual(MeetingLayoutPolicy.captionShare(side: side, expanded: true, quoting: true),
                           MeetingLayoutPolicy.captionShare(side: side, expanded: true))
        }
    }

    func testEightGenerationPathsAndBounds() {
        for online in [false, true] {
            XCTAssertEqual(LiveAction.decide(answering: false, input: " \n", online: online), .disabled)
            XCTAssertEqual(LiveAction.decide(answering: true, input: "　", online: online), online ? .choices : .enterText)
            for answering in [true, false] {
                XCTAssertEqual(LiveAction.decide(answering: answering, input: "下午確認", online: online), online ? .single : .local)
                XCTAssertEqual(LiveAction.decide(answering: answering, input: String(repeating: "字", count: 301), online: online), .disabled)
            }
        }
    }

    func testQuoteOnlyLooksBackAcrossRelevantFinals() throws {
        var rows = sampleTranscript()
        let target = rows.segments[6]
        let locked = LockedQuestion(target, in: rows)
        XCTAssertEqual(locked.prior, (1...5).map { "議題\($0)" })
        XCTAssertNotNil(rows.correct(rows.segments[4], to: "別件です。"))
        XCTAssertEqual(LockedQuestion(target, in: rows).prior, ["別件です。", "議題5"])
        XCTAssertEqual(locked.text, "議題6")
        let other = UUID()
        rows.pauseRecognition()
        rows.resumeRecognition(other, elapsed: 12)
        _ = rows.accept(.init(session: other, span: .init(start: 0, end: 100), text: "再開", final: true))
        let last = try XCTUnwrap(rows.segments.last)
        XCTAssertTrue(LockedQuestion(last, in: rows).prior.isEmpty)
    }

    func testUnrelatedAndPrivateTermsNeverEnterPayload() throws {
        let term = GlossaryEntry(term: "社内案件", reading: "", meaning: "私有词", allowGeneration: false)
        let context = LiveRequest.context(input: "社内案件", custom: [term])
        XCTAssertTrue(context.captions.isEmpty)
        XCTAssertFalse(context.terms.joined().contains("私有词"))
        let req = LiveRequest(purpose: .choices, text: "日付は？", context: context)
        for api in [WireAPI.chat, .responses] {
            let data = try req.encode(model: "example", api: api)
            let body = String(decoding: data, as: UTF8.self)
            XCTAssertTrue(body.contains("日付は？"))
            XCTAssertFalse(body.contains("会前信息"))
            XCTAssertFalse(body.contains("私有词"))
        }
    }

    func testCompleteDistinctBilingualOptionsOnly() throws {
        XCTAssertEqual(try LiveRequest.options(sampleChoices).last?.ja, "まず確認します。")
        XCTAssertThrowsError(try LiveRequest.options("[]"))
        XCTAssertThrowsError(try LiveRequest.options(sampleChoices.replacingOccurrences(of: "まず確認します。", with: "絶対に可能です。")))
        XCTAssertThrowsError(try LiveRequest.options(sampleChoices.replacingOccurrences(of: "还没有定", with: "已经确定。")))
        XCTAssertThrowsError(try LiveRequest.options(sampleChoices.replacingOccurrences(of: "決まりました。", with: "not valid")))
    }

    func testEnhancementRejectsChangedNumbersAndLostNegation() throws {
        let req = LiveRequest(purpose: .translation, text: "12日までに完了できません。", context: .init())
        XCTAssertEqual(try req.checkedTranslation("12号前无法完成。"), "12号前无法完成。")
        XCTAssertThrowsError(try req.checkedTranslation("12号前可以完成。"))
        XCTAssertThrowsError(try req.checkedTranslation("21号前无法完成。"))
        XCTAssertThrowsError(try req.checkedTranslation("1月2日前无法完成。"))
        let tentative = LiveRequest(purpose: .translation, text: "来週かもしれません。", context: .init())
        XCTAssertThrowsError(try tentative.checkedTranslation("不会在下周。"))
        XCTAssertEqual(try tentative.checkedTranslation("可能是下周。"), "可能是下周。")
        XCTAssertThrowsError(try req.checkedTranslation("12日までに完成。"))
    }

    func testAutomaticCorrectionIsConservativeReversibleAndRevisionBound() throws {
        let original = "本番リリスを確認します。"
        let corrected = try XCTUnwrap(LiveCorrection.replacement(for: original, context: "リリース", custom: []))
        XCTAssertEqual(corrected, "本番リリースを確認します。")
        XCTAssertNil(LiveCorrection.replacement(for: original, context: "", custom: []))
        for phrase in ["人生システム", "新システム", "利率", "本番リリスは12日", "佐藤さんの本番リリス"] {
            XCTAssertNil(LiveCorrection.replacement(for: phrase, context: "リリース 申請システム", custom: []))
        }
        var rows = Transcript()
        let session = rows.begin()
        let event = RecognitionEvent(session: session, span: .init(start: 0, end: 100), text: original, final: true)
        let before = try XCTUnwrap(rows.accept(event))
        let auto = try XCTUnwrap(rows.autoCorrect(rows.segments[0], to: corrected))
        XCTAssertFalse(rows.enhance(before, chinese: "旧译"))
        XCTAssertNil(rows.accept(event))
        XCTAssertEqual(rows.segments[0].originalJapanese, original)
        XCTAssertTrue(rows.enhance(auto, chinese: "核对正式发布。"))
        XCTAssertFalse(rows.complete(auto, .translated("迟到的本地结果")))
        let manual = try XCTUnwrap(rows.correct(rows.segments[0], to: original))
        XCTAssertFalse(rows.enhance(auto, chinese: "旧 AI 结果"))
        XCTAssertNil(rows.autoCorrect(rows.segments[0], to: corrected))
        XCTAssertTrue(rows.complete(manual, .translated("本地结果")))
        XCTAssertTrue(rows.enhance(manual, chinese: "当前译文"))
        rows.stop()
        XCTAssertFalse(rows.enhance(manual, chinese: "结束后到达"))
    }

    func testJoinIncompleteNegationButSeparateNewTopic() {
        var buffer = CaptionAssembler()
        let session = UUID()
        func line(_ start: Int64, _ text: String) -> RecognitionEvent {
            .init(session: session, span: .init(start: start, end: start + 100_000), text: text, final: true)
        }
        XCTAssertTrue(buffer.accept(line(0, "完了していませ")).isEmpty)
        XCTAssertEqual(buffer.accept(line(700_000, "ん。")).first?.text, "完了していません。")
        XCTAssertTrue(buffer.accept(line(900_000, "日程について")).isEmpty)
        XCTAssertEqual(buffer.accept(line(1_100_000, "次に仕様です。")).map(\.text), ["日程について", "次に仕様です。"])
    }
}

#if !SWIFT_PACKAGE
private actor RequestLog {
    private(set) var choices = 0
    private(set) var singles: [ExpressionRequest] = []
    private(set) var targets: [String] = []
    private(set) var analyses = 0
    func identify() -> String { analyses += 1; return "[1]" }
    func answer(_ text: String) -> String { targets.append(text); return sampleChoices }
    func record(_ request: ExpressionRequest) { singles.append(request) }
    func options() -> String { choices += 1; return sampleChoices }
}

final class LiveConversationTests: XCTestCase {
    @MainActor func testQuoteFocusAffectsBothRequestsAndKeepsDraftAndOriginalContext() async throws {
        let log = RequestLog()
        let conversation = LiveConversation(services: .init(generate: { request, _, _ in
            await log.record(request)
            return "確認しています。"
        }, backTranslate: { _ in "正在确认。" }, live: { request, _, _ in
            await log.answer(request.text)
        }))
        var rows = sampleTranscript()
        let text = "お疲れ様です。進捗は？いつ終わりますか？"
        let id = rows.segments[6].id
        _ = rows.correct(rows.segments[6], to: text)
        conversation.resume()
        conversation.setGrants(speech: true, captions: false)
        conversation.draft = "普通草稿"
        conversation.quote(try XCTUnwrap(rows.row(id: id)), in: rows)
        conversation.quoteExpanded = true
        conversation.toggleTarget(1)
        let config = ExpressionConfig(enabled: true)
        await conversation.generate(config: config, speed: .balanced, custom: [])?.value
        let sent = await log.targets
        XCTAssertEqual(sent, ["いつ終わりますか？"])
        XCTAssertFalse(conversation.quoteExpanded)
        XCTAssertTrue(conversation.page.showingOptions)
        conversation.draft = "还在确认"
        await conversation.generate(config: config, speed: .balanced, custom: [])?.value
        let requests = await log.singles
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.purpose, .directAnswer("いつ終わりますか？"))
        XCTAssertEqual(request.context.captions.count, 5)
        XCTAssertEqual(request.context.captions.last, text)
        conversation.toggleTarget(1)
        XCTAssertNil(conversation.page.result)
        XCTAssertEqual(conversation.draft, "还在确认")
        conversation.closeQuestion()
        XCTAssertEqual(conversation.draft, "普通草稿")
    }

    @MainActor func testDeviceJudgmentRequiresGrantAndNeverCallsRelayOnExpand() async throws {
        let log = RequestLog()
        let conversation = LiveConversation(services: .init(live: { _, _, _ in
            await log.options()
        }, identifyQuestions: { _, _ in await log.identify() }))
        var rows = sampleTranscript()
        _ = rows.correct(rows.segments[1], to: "お疲れ様です。仕様書を拝見できればと。")
        conversation.resume()
        conversation.quote(rows.segments[1], in: rows)
        conversation.quoteExpanded = true
        XCTAssertEqual(conversation.page.analysis?.targets, [])
        let before = await log.analyses
        XCTAssertEqual(before, 0)
        conversation.setGrants(speech: true, captions: false)
        for _ in 0..<100 {
            if conversation.page.analysis?.targets == [1] { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(conversation.page.analysis?.preview, "仕様書を拝見できればと。")
        let relayCalls = await log.choices
        XCTAssertEqual(relayCalls, 0)
    }

    @MainActor func testExplicitGenerationSelectionCacheAndOrdinaryDraftRestoration() async throws {
        let log = RequestLog()
        let services = ExpressionServices(generate: { request, _, _ in
            await log.record(request)
            return "午後に確認します。"
        }, backTranslate: { _ in "下午确认。" }, live: { _, _, _ in await log.options() })
        let conversation = LiveConversation(services: services)
        let rows = sampleTranscript()
        let config = ExpressionConfig(enabled: true)
        conversation.resume()
        conversation.setGrants(speech: true, captions: false)
        conversation.edit("下午确认")
        await conversation.generate(config: config, speed: .balanced, custom: [])?.value
        let original = try XCTUnwrap(conversation.page.result?.id)
        conversation.quote(rows.segments[6], in: rows)
        let preflight = await log.choices
        XCTAssertEqual(preflight, 0)
        XCTAssertTrue(conversation.page.draft.isEmpty)
        await conversation.generate(config: config, speed: .balanced, custom: [])?.value
        XCTAssertTrue(conversation.page.showingOptions)
        XCTAssertEqual(conversation.history.count, 1)
        let first = try XCTUnwrap(conversation.page.options.first)
        conversation.select(first)
        XCTAssertEqual(conversation.page.result?.version.translation, first.zh)
        conversation.showOptions()
        conversation.select(try XCTUnwrap(conversation.page.options.last))
        let calls = await log.choices
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(conversation.history.count, 3)
        await conversation.generate(config: config, speed: .balanced, custom: [], rewrite: true)?.value
        let sent = await log.singles
        XCTAssertEqual(sent.first?.purpose, .expression)
        XCTAssertTrue(sent.first?.context.captions.isEmpty == true)
        XCTAssertEqual(sent.last?.purpose, .directAnswer("議題6"))
        XCTAssertEqual(sent.last?.input, "我先确认")
        XCTAssertEqual(sent.last?.context.captions.last, "議題5")
        conversation.closeQuestion()
        XCTAssertEqual(conversation.page.result?.id, original)
        XCTAssertEqual(conversation.page.draft, "下午确认")
    }

    @MainActor func testOfflineEmptyAnswerNeverInventsAndNonemptyFallsBack() async {
        let services = ExpressionServices(generate: { _,_,_ in throw ExpressionFailure.timeout },
            translate: { input in input == "请稍候" ? "少々お待ちください。" : "" },
            backTranslate: { _ in "请稍候。" }, live: { _,_,_ in "[]" })
        let conversation = LiveConversation(services: services)
        let rows = sampleTranscript()
        let config = ExpressionConfig(enabled: true)
        conversation.resume()
        conversation.quote(rows.segments[1], in: rows)
        XCTAssertNil(conversation.generate(config: config, speed: .balanced, custom: []))
        conversation.setGrants(speech: true, captions: false)
        await conversation.generate(config: config, speed: .balanced, custom: [])?.value
        XCTAssertTrue(conversation.page.options.isEmpty)
        XCTAssertTrue(conversation.history.isEmpty)
        XCTAssertNotNil(conversation.note)
        conversation.edit("请稍候")
        await conversation.generate(config: config, speed: .balanced, custom: [])?.value
        XCTAssertEqual(conversation.page.result?.version.text, "少々お待ちください。")
        XCTAssertTrue(conversation.page.result?.version.local == true)
    }

    @MainActor func testDraftBindingInvalidatesAnAlreadyRunningAnswer() async throws {
        let log = RequestLog()
        let conversation = LiveConversation(services: .init(live: { _, _, _ in
            let options = await log.options()
            // The underlying client returns the old response even after cancellation.
            try? await Task.sleep(for: .seconds(4))
            return options
        }))
        let rows = sampleTranscript()
        conversation.resume()
        conversation.setGrants(speech: true, captions: false)
        conversation.draft = "原来的发言"
        conversation.quote(rows.segments[2], in: rows)
        let request = try XCTUnwrap(conversation.generate(config: .init(enabled: true), speed: .balanced, custom: []))
        for _ in 0..<200 {
            if await log.choices == 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let started = await log.choices
        XCTAssertEqual(started, 1)
        conversation.draft = "我还需要核对"
        XCTAssertFalse(conversation.working)
        await request.value
        XCTAssertEqual(conversation.page.draft, "我还需要核对")
        XCTAssertFalse(conversation.page.showingOptions)
        XCTAssertTrue(conversation.page.options.isEmpty)
        XCTAssertTrue(conversation.history.isEmpty)
        conversation.closeQuestion()
        XCTAssertEqual(conversation.draft, "原来的发言")
    }

    @MainActor func testSwitchQuestionPauseAndMeetingBoundaryRejectLateResults() async {
        let conversation = LiveConversation(services: .init(translate: { _ in "古い回答です。" }, backTranslate: { _ in "" }))
        let rows = sampleTranscript()
        let config = ExpressionConfig()
        conversation.resume()
        conversation.edit("普通发言")
        conversation.quote(rows.segments[2], in: rows)
        conversation.edit("回答草稿")
        let old = conversation.generate(config: config, speed: .balanced, custom: [])
        conversation.quote(rows.segments[5], in: rows)
        await old?.value
        XCTAssertNil(conversation.page.result)
        conversation.quote(rows.segments[2], in: rows)
        XCTAssertEqual(conversation.page.draft, "回答草稿")
        conversation.setGrants(speech: true, captions: true)
        conversation.suspend(revoke: true)
        XCTAssertFalse(conversation.speechAllowed || conversation.captionsAllowed)
        XCTAssertNil(conversation.generate(config: config, speed: .balanced, custom: []))
        conversation.resume()
        XCTAssertEqual(conversation.page.draft, "回答草稿")
        conversation.closeQuestion()
        XCTAssertEqual(conversation.page.draft, "普通发言")
        conversation.reset()
        XCTAssertFalse(conversation.enabled)
        XCTAssertTrue(conversation.history.isEmpty)
        XCTAssertTrue(conversation.page.draft.isEmpty)
    }
}
#endif
