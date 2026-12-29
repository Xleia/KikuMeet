#if !SWIFT_PACKAGE
import XCTest
@testable import Asakai

final class MeetingAssistantTests: XCTestCase {
    func testLocalReadingOverridePreservesOriginalAndUsesLongestTerm() {
        let input = "単体テストの単体テストです。"
        let readings = [GlossaryEntry(term: "単体", reading: "たんたい", meaning: "单体"),
                        GlossaryEntry(term: "単体テスト", reading: "たんたいテスト", meaning: "单元测试")]
        let units = ReadingUnit.units(input, custom: readings)
        XCTAssertEqual(units.map(\.word).joined(), input)
        XCTAssertEqual(units.filter { $0.word == "単体テスト" }.compactMap(\.kana), ["たんたいテスト", "たんたいテスト"])
    }

    private func isolatedDefaults() -> UserDefaults {
        let suite = "MeetingAssistantTests." + UUID().uuidString
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        return UserDefaults(suiteName: suite)!
    }

    @MainActor func testReportIsOneOffAndEditInvalidatesIt() async {
        let defaults = isolatedDefaults()
        let service = ExpressionServices(generate: { request, _, _ in
            XCTAssertEqual(request.purpose, .report(2))
            XCTAssertTrue(request.context.captions.isEmpty)
            XCTAssertEqual(request.context.preparation, "会议背景：样例")
            return "昨日は確認しました。\n完了時期は未定です。"
        })
        let assistant = MeetingAssistant(services: service, defaults: defaults)
        let writer = ExpressionModel(services: service, defaults: defaults)
        writer.apply(ExpressionConfig(enabled: true))
        writer.draft = "独立的输入"
        XCTAssertNil(assistant.generateReport(writer: writer))
        assistant.save(.init(background: "样例", yesterday: "确认", estimate: "未定"), useBackground: false)
        await assistant.generateReport(writer: writer)?.value
        XCTAssertEqual(assistant.report?.lines.count, 2)
        XCTAssertFalse(assistant.permission.background)
        XCTAssertEqual(writer.draft, "独立的输入")
        XCTAssertNil(writer.current)
        assistant.save(.init(today: "测试"), useBackground: true)
        XCTAssertNil(assistant.report)
        let next = MeetingAssistant(defaults: defaults)
        XCTAssertTrue(next.preparation.fields.isEmpty)
        XCTAssertEqual(next.permission, MeetingPermission())
    }

    @MainActor func testNetworkFailureAndConflictUseDifferentPaths() async {
        let defaults = isolatedDefaults()
        let service = ExpressionServices(generate: { request, _, _ in
            if request.input.contains("冲突") { throw ExpressionFailure.clarify }
            throw ExpressionFailure.timeout
        }, translate: { _ in "確認します。" })
        let assistant = MeetingAssistant(services: service, defaults: defaults)
        let writer = ExpressionModel(services: service, defaults: defaults)
        writer.apply(ExpressionConfig(enabled: true))
        assistant.save(.init(today: "确认"), useBackground: false)
        await assistant.generateReport(writer: writer)?.value
        XCTAssertEqual(assistant.report?.local, true)
        assistant.save(.init(today: "冲突"), useBackground: false)
        await assistant.generateReport(writer: writer)?.value
        XCTAssertNil(assistant.report)
        XCTAssertEqual(assistant.reportMessage, ExpressionFailure.clarify.localizedDescription)
    }

    @MainActor func testPriorDraftSurvivesFailedStartButNotStopOrClear() async {
        let model = MeetingModel()
        let draft = MeetingPreparation(today: "自拟练习")
        model.assistant.save(draft, useBackground: true)
        model.authorized = true
        await model.start(using: { _ in throw AppFailure("fixture") })?.value
        XCTAssertEqual(model.assistant.preparation, draft)
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        XCTAssertTrue(model.assistant.live)
        XCTAssertTrue(model.assistant.permission.background)
        model.assistant.setCaptions(true)
        model.stop()
        XCTAssertEqual(model.assistant.permission, MeetingPermission())
        XCTAssertTrue(model.assistant.preparation.fields.isEmpty)
        model.assistant.save(draft, useBackground: true)
        model.clear()
        XCTAssertTrue(model.assistant.preparation.fields.isEmpty)
    }

    @MainActor func testHistoryBoundedBySelectedQuestionAndRevision() async throws {
        var transcript = Transcript()
        let id = transcript.begin()
        let defaults = isolatedDefaults()
        let service = ExpressionServices(generate: { request, _, _ in
            XCTAssertEqual(request.purpose, .answer(.pending, "できますか。"))
            XCTAssertEqual(request.input, "尚未确认")
            XCTAssertEqual(request.context.captions, ["先の発言。"])
            return "確認が必要です。"
        })
        let writer = ExpressionModel(services: service, defaults: defaults)
        writer.apply(ExpressionConfig(enabled: true))
        let assistant = MeetingAssistant(services: service, defaults: defaults)
        assistant.began()
        assistant.setCaptions(true)
        for (i, text) in ["先の発言。", "できますか。", "後の発言。"].enumerated() {
            _ = transcript.accept(.init(session: id, span: .init(start: Int64(i), end: Int64(i+1)), text: text, final: true))
            assistant.received(transcript)
        }
        XCTAssertEqual(assistant.question?.text, "できますか。")
        XCTAssertFalse(assistant.answering)
        assistant.select(transcript.segments[1])
        assistant.stance = .pending
        assistant.supplement = "尚未确认"
        await assistant.generateAnswer(writer: writer, transcript: transcript)?.value
        XCTAssertEqual(assistant.answer, "確認が必要です。")
        XCTAssertNil(assistant.generateAnswer(writer: writer, transcript: transcript))
        XCTAssertEqual(assistant.answerMessage, "已复用本场回答")
        _ = transcript.accept(.init(session: id, span: .init(start: 1, end: 2), text: "変更です。", final: true))
        assistant.received(transcript)
        XCTAssertNil(assistant.answer)
        XCTAssertNil(assistant.question)
        XCTAssertFalse(assistant.pinned)
        XCTAssertTrue(assistant.supplement.isEmpty)
    }

    @MainActor func testAutomaticDoesNotGrantContextAndCancelInvalidatesWork() async {
        let defaults = isolatedDefaults()
        let service = ExpressionServices(generate: { request, _, _ in
            XCTAssertTrue(request.context.captions.isEmpty)
            XCTAssertTrue(request.context.preparation.isEmpty)
            try await Task.sleep(for: .milliseconds(50))
            return "確認します。"
        })
        let writer = ExpressionModel(services: service, defaults: defaults)
        writer.apply(ExpressionConfig(enabled: true))
        let assistant = MeetingAssistant(services: service, defaults: defaults)
        assistant.began()
        assistant.setAutomatic(true, writer: writer)
        var transcript = Transcript()
        let id = transcript.begin()
        for final in [false, true] {
            _ = transcript.accept(.init(session: id, span: .init(start: 1, end: 2), text: "可能ですか。", final: final))
            assistant.received(transcript)
            XCTAssertEqual(assistant.answering, final)
        }
        assistant.revoke()
        XCTAssertFalse(assistant.permission.automatic)
        XCTAssertFalse(assistant.answering)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertNil(assistant.answer)
    }

    @MainActor func testAnswerConfirmationRejectsChangedContextAndRevokedPreview() async throws {
        let service = ExpressionServices(generate: { _, _, _ in
            XCTFail("Stale preview must not reach the configured service")
            return "確認します。"
        })
        let model = MeetingModel(defaults: isolatedDefaults(), services: service)
        let assistant = model.assistant, writer = model.writer
        writer.apply(.init(enabled: true))
        assistant.began()
        assistant.setCaptions(true)
        var transcript = Transcript()
        let run = transcript.begin()
        let before = AudioSpan(start: 0, end: 5)
        _ = transcript.accept(.init(session: run, span: before, text: "昨日の件です。", final: true))
        _ = transcript.accept(.init(session: run, span: .init(start: 5, end: 8), text: "可能ですか。", final: true))
        assistant.received(transcript)
        let shown = try XCTUnwrap(assistant.previewAnswer(writer: writer, transcript: transcript))
        XCTAssertTrue(assistant.pinned)
        _ = transcript.accept(.init(session: run, span: before, text: "今日の件です。", final: true))
        assistant.received(transcript)
        XCTAssertEqual(shown.request.context.captions, ["昨日の件です。"])
        XCTAssertNil(assistant.generateAnswer(writer: writer, transcript: transcript, confirming: shown))
        XCTAssertFalse(assistant.answering)
        XCTAssertNotNil(assistant.answerMessage)
        assistant.setCaptions(false)
        let next = try XCTUnwrap(assistant.previewAnswer(writer: writer, transcript: transcript))
        model.background()
        model.foreground()
        XCTAssertNil(assistant.generateAnswer(writer: writer, transcript: transcript, confirming: next))
        XCTAssertFalse(assistant.answering)
    }

    @MainActor func testPinnedContextRevisionInvalidatesAnswerButLaterRowsDoNot() async throws {
        let service = ExpressionServices(generate: { _, _, _ in "確認します。" })
        let model = MeetingModel(defaults: isolatedDefaults(), services: service)
        let assistant = model.assistant, writer = model.writer
        writer.apply(.init(enabled: true))
        assistant.began()
        assistant.setCaptions(true)
        var transcript = Transcript()
        let run = transcript.begin()
        let before = AudioSpan(start: 0, end: 5)
        _ = transcript.accept(.init(session: run, span: before, text: "昨日の件です。", final: true))
        _ = transcript.accept(.init(session: run, span: .init(start: 5, end: 8), text: "可能ですか。", final: true))
        assistant.received(transcript)
        let shown = try XCTUnwrap(assistant.previewAnswer(writer: writer, transcript: transcript))
        _ = transcript.accept(.init(session: run, span: .init(start: 8, end: 9), text: "別の件です。", final: true))
        assistant.received(transcript)
        await assistant.generateAnswer(writer: writer, transcript: transcript, confirming: shown)?.value
        XCTAssertEqual(assistant.answer, "確認します。")
        _ = transcript.accept(.init(session: run, span: before, text: "来月の件です。", final: true))
        assistant.received(transcript)
        XCTAssertNil(assistant.answer)
        XCTAssertTrue(assistant.pinned)
        XCTAssertFalse(assistant.answering)
    }

    @MainActor func testChangingServiceRevokesPermissionsAndCancelsInFlightReportImmediately() async {
        let service = ExpressionServices(generate: { _, _, _ in "古い報告です。" })
        let model = MeetingModel(defaults: isolatedDefaults(), services: service)
        let assistant = model.assistant, writer = model.writer
        writer.apply(.init(enabled: true))
        assistant.save(.init(today: "确认"), useBackground: true)
        assistant.began()
        assistant.setCaptions(true)
        assistant.setAutomatic(true, writer: writer)
        let job = assistant.generateReport(writer: writer)
        XCTAssertTrue(assistant.reporting)
        writer.apply(.init(enabled: true, balanced: "other"))
        XCTAssertEqual(assistant.permission, MeetingPermission())
        XCTAssertFalse(assistant.reporting)
        await job?.value
        XCTAssertNil(assistant.report)
        XCTAssertEqual(assistant.preparation.today, "确认")
    }

    @MainActor func testRewriteFailureKeepsPriorReportInsteadOfReplacingItWithFallback() async {
        let service = ExpressionServices(generate: { request, _, _ in
            if request.previous != nil { throw ExpressionFailure.timeout }
            return "確認します。"
        }, translate: { _ in XCTFail("Rewrite must preserve the original"); return "翻訳です。" })
        let model = MeetingModel(defaults: isolatedDefaults(), services: service)
        model.writer.apply(.init(enabled: true))
        model.assistant.save(.init(today: "确认"), useBackground: false)
        await model.assistant.generateReport(writer: model.writer)?.value
        await model.assistant.generateReport(writer: model.writer, rephrase: true)?.value
        XCTAssertEqual(model.assistant.report?.text, "確認します。")
        XCTAssertEqual(model.assistant.report?.local, false)
        XCTAssertNotNil(model.assistant.reportMessage)
    }

    @MainActor func testPreferencesAloneSurviveMeetingBoundary() async {
        let defaults = isolatedDefaults()
        let assistant = MeetingAssistant(defaults: defaults)
        assistant.count = 3
        assistant.preference = "简短"
        assistant.began()
        assistant.setCaptions(true)
        XCTAssertTrue(assistant.permission.captions)
        assistant.count = 10
        XCTAssertFalse(assistant.permission.captions)
        assistant.count = 3
        assistant.stopped()
        let next = MeetingAssistant(defaults: defaults)
        XCTAssertEqual(next.count, 3)
        XCTAssertEqual(next.preference, "简短")
        XCTAssertEqual(next.permission, MeetingPermission())
    }
}
#endif
