import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class CoreTests: XCTestCase {
    private func event(_ id: UUID, _ start: Int64, _ end: Int64, _ text: String, _ final: Bool = true) -> RecognitionEvent {
        .init(session: id, span: .init(start: start, end: end), text: text, final: final)
    }
    func testVolatileRevisionAndRevocation() {
        var t = Transcript(); let id = t.begin()
        XCTAssertNil(t.accept(event(id, 0, 100, "調査", false)))
        XCTAssertNil(t.accept(event(id, 0, 150, "影響調査", false)))
        XCTAssertEqual(t.provisional, "影響調査")
        XCTAssertNil(t.accept(event(id, 0, 150, "", false)))
        XCTAssertEqual(t.provisional, "")
        XCTAssertNotNil(t.accept(event(id, 0, 150, "影響調査")))
        XCTAssertEqual(t.segments.count, 1); XCTAssertEqual(t.provisional, "")
        XCTAssertNil(t.accept(event(id, 0, 150, "古い", false)))
        XCTAssertEqual(t.provisional, "")
    }
    func testShortPreviewsAppearBeforeTranslationAndFinalization() throws {
        var t = Transcript()
        let id = t.begin()
        let first = event(id, 1_000_000, 1_250_000, "本日", false)
        XCTAssertNil(t.accept(first, elapsed: 1.5))
        XCTAssertEqual(t.provisional, "本日")
        XCTAssertEqual(t.timing.firstTextCount, 2)
        XCTAssertEqual(try XCTUnwrap(t.timing.firstTextMS), 500, accuracy: 0.01)
        XCTAssertNil(t.accept(first, elapsed: 1.6))
        XCTAssertNil(t.accept(event(id, 1_000_000, 1_700_000, "本日中", false), elapsed: 1.75))
        XCTAssertEqual(t.provisional, "本日中")
        XCTAssertEqual(t.timing.previewCount, 2)
        XCTAssertEqual(try XCTUnwrap(t.timing.lastPreviewGapMS), 250, accuracy: 0.01)
        XCTAssertTrue(t.segments.isEmpty)

        let token = try XCTUnwrap(t.accept(event(id, 1_000_000, 2_000_000, "本日中です。"), elapsed: 2.5))
        XCTAssertEqual(t.provisional, "")
        XCTAssertEqual(t.row(for: token)?.translation, .pending)
        XCTAssertEqual(try XCTUnwrap(t.timing.finalLagMS), 500, accuracy: 0.01)
        XCTAssertNil(t.accept(event(id, 5_000_000, 5_400_000, "次に", false), elapsed: 5.5))
        XCTAssertEqual(try XCTUnwrap(t.timing.lastPreviewGapMS), 250, accuracy: 0.01)
    }

    func testPreviewDiagnosticsIgnoreStaleResultsAndResetOnRestart() {
        var t = Transcript()
        let id = t.begin()
        XCTAssertNotNil(t.accept(event(id, 0, 500_000, "はい"), elapsed: 1))
        XCTAssertEqual(t.timing.firstTextCount, 2)
        XCTAssertNil(t.accept(event(id, 0, 500_000, "古い", false), elapsed: 1.1))
        XCTAssertEqual(t.timing.previewCount, 0)
        t.stop()
        XCTAssertEqual(t.timing.firstTextCount, 2)
        _ = t.begin()
        XCTAssertNil(t.accept(event(id, 0, 600_000, "旧会話", false), elapsed: 1.2))
        XCTAssertNil(t.timing.firstTextMS)
        XCTAssertNil(t.timing.finalLagMS)
        XCTAssertEqual(t.timing.firstTextCount, 0)
        XCTAssertEqual(t.timing.previewCount, 0)
    }

    func testDuplicateVersusRealRepeat() {
        var t = Transcript(); let id = t.begin()
        XCTAssertNotNil(t.accept(event(id, 0, 100, "はい")))
        XCTAssertNil(t.accept(event(id, 0, 100, "はい")))
        XCTAssertNil(t.accept(event(id, 0, 110, "はい")))
        XCTAssertNotNil(t.accept(event(id, 110, 200, "はい")))
        XCTAssertEqual(t.segments.count, 2)
    }
    func testOutOfOrderAndRevision() throws {
        var t = Transcript(); let id = t.begin()
        let a = try XCTUnwrap(t.accept(event(id, 0, 100, "一")))
        let b = try XCTUnwrap(t.accept(event(id, 100, 200, "二")))
        XCTAssertTrue(t.complete(b, .translated("二")))
        let a2 = try XCTUnwrap(t.accept(event(id, 0, 100, "一番")))
        XCTAssertFalse(t.complete(a, .translated("旧")))
        XCTAssertTrue(t.complete(a2, .translated("第一")))
        XCTAssertEqual(t.segments.map(\.translation), [.translated("第一"), .translated("二")])
    }
    func testStopAndRestartLateCallbacks() throws {
        var t = Transcript(); let id = t.begin()
        let key = try XCTUnwrap(t.accept(event(id, 0, 100, "はい")))
        t.stop(); XCTAssertFalse(t.complete(key, .translated("是")))
        XCTAssertNil(t.accept(event(id, 100, 200, "古い")))
        let fresh = t.begin(); XCTAssertNotEqual(id, fresh)
        XCTAssertNil(t.accept(event(id, 0, 100, "古い")))
        XCTAssertTrue(t.segments.isEmpty)
    }
    func testWholeMeetingRetentionAndStop() throws {
        var t = Transcript(); let id = t.begin()
        let old = try XCTUnwrap(t.accept(event(id, 0, 10, "先")))
        for i in 1...1000 { _ = t.accept(event(id, Int64(i*10), Int64(i*10+10), "行")) }
        XCTAssertEqual(t.segments.count, 1001)
        XCTAssertTrue(t.complete(old, .translated("最早一句")))
        XCTAssertNil(t.accept(event(id, 0, 10, "先")))
        t.stop()
        XCTAssertEqual(t.segments.count, 1001)
        XCTAssertEqual(t.segments.first?.translation, .translated("最早一句"))
        XCTAssertNil(t.accept(event(id, 10010, 10020, "旧回调")))
        t.clear(); XCTAssertTrue(t.segments.isEmpty); XCTAssertNil(t.session)
    }
    func testHistoryChronologicalInsertionAndOldRevision() throws {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 200, 300, "三"))
        let first = try XCTUnwrap(t.accept(event(id, 0, 100, "一")))
        _ = t.accept(event(id, 100, 200, "二"))
        XCTAssertEqual(t.segments.map(\.japanese), ["一", "二", "三"])
        let revision = try XCTUnwrap(t.accept(event(id, 0, 100, "第一")))
        XCTAssertFalse(t.complete(first, .translated("旧")))
        XCTAssertTrue(t.complete(revision, .translated("第一")))
        _ = t.accept(event(id, 0, 200, "第一、第二"))
        XCTAssertEqual(t.segments.map(\.japanese), ["第一、第二", "三"])
        XCTAssertNil(t.accept(event(id, 150, 250, "部分重叠")))
    }
    func testRetryInvalidatesOldToken() throws {
        var t = Transcript(); let id = t.begin()
        let a = try XCTUnwrap(t.accept(event(id, 0, 100, "はい")))
        XCTAssertTrue(t.complete(a, .failed("missing")))
        let b = try XCTUnwrap(t.retry(a.segment))
        XCTAssertFalse(t.complete(a, .translated("迟到")))
        XCTAssertTrue(t.complete(b, .translated("是")))
    }
    func testAcceptanceFixturesAndFallback() {
        let d = DemoLine.lines
        XCTAssertEqual(ReplyPolicy.classify(d[0].japanese), .statement)
        XCTAssertTrue(ReplyPolicy.fallback(for: d[0].japanese).isEmpty)
        XCTAssertTrue(d[0].chinese.contains("还没结束"))
        XCTAssertEqual(ReplyPolicy.classify(d[1].japanese), .question)
        XCTAssertTrue(d[1].chinese.contains("今天之内")); XCTAssertTrue(d[1].chinese.hasSuffix("？"))
        XCTAssertEqual(ReplyPolicy.classify(d[2].japanese), .request)
        XCTAssertTrue(d[2].chinese.contains("明天上午")); XCTAssertTrue(d[2].chinese.contains("再确认一次"))
        for row in d.dropFirst() {
            let replies = ReplyPolicy.choose(output: nil, for: row.japanese)
            XCTAssertEqual(replies.map(\.kind), [.confirm, .yes, .no])
            XCTAssertFalse(replies[0].japanese.contains("本日"))
            XCTAssertFalse(replies[0].japanese.contains("完了"))
            XCTAssertEqual(ReplyPolicy.choose(output: "今日は完了します", for: row.japanese), replies)
        }
    }
    func testModelOutputValidation() {
        let question = DemoLine.lines[1].japanese
        XCTAssertNotNil(ReplyPolicy.validated("c1,y2,n1", for: question))
        XCTAssertNil(ReplyPolicy.validated("y2,c1,n1", for: question))
        XCTAssertNil(ReplyPolicy.validated("c1,y2,本日完了", for: question))
        XCTAssertNil(ReplyPolicy.validated("c1,y2,n1", for: DemoLine.lines[0].japanese))
    }
    func testExternalUnplugAndSwitch() {
        let usb = InputIdentity(uid: "usb-1", kind: .external)
        let guardrail = RouteGuard(expected: usb)
        XCTAssertTrue(guardrail.permits([usb]))
        XCTAssertFalse(guardrail.permits([]))
        XCTAssertFalse(guardrail.permits([.init(uid: "mic", kind: .microphone)]))
        XCTAssertFalse(guardrail.permits([.init(uid: "usb-2", kind: .external)]))
    }
    func testCoveredRangeReplacement() throws {
        var t = Transcript(); let id = t.begin()
        let old = try XCTUnwrap(t.accept(event(id, 0, 100, "一")))
        _ = t.accept(event(id, 100, 200, "二"))
        _ = t.accept(event(id, 0, 200, "一、二"))
        XCTAssertEqual(t.segments.map(\.japanese), ["一、二"])
        XCTAssertFalse(t.complete(old, .translated("旧")))
    }
    func testTextOnlyRetryAfterStopUsesFreshEpoch() throws {
        var t = Transcript(); let id = t.begin()
        let old = try XCTUnwrap(t.accept(event(id, 0, 100, "はい")))
        t.stop(); XCTAssertEqual(t.segments[0].translation, .failed("已停止；可手动重试"))
        t.resumeTextWork(); let new = try XCTUnwrap(t.retry(old.segment))
        XCTAssertNotEqual(old.session, new.session)
        XCTAssertFalse(t.complete(old, .translated("迟到")))
        XCTAssertNil(t.accept(event(id, 100, 200, "旧音频")))
        XCTAssertTrue(t.complete(new, .translated("是")))
    }
    func testConfirmationRequestSpecificAndUnrelatedOutputRejected() {
        let text = DemoLine.lines[2].japanese
        XCTAssertEqual(ReplyPolicy.fallback(for: text).map(\.id), ["c3", "y3", "n3"])
        XCTAssertNil(ReplyPolicy.validated("c1,y1,n2", for: text))
        XCTAssertNotNil(ReplyPolicy.validated("c3,y3,n3", for: text))
    }
    func testThreeIndependentStartStopCycles() {
        var t = Transcript()
        for i in 0..<3 {
            let id = t.begin()
            XCTAssertNotNil(t.accept(event(id, 0, 100, "確認 \(i)")))
            t.stop()
            XCTAssertNil(t.accept(event(id, 100, 200, "遅延")))
        }
        XCTAssertEqual(t.segments.count, 1)
    }

    func testPinnedReplyStaysBoundAndClearsWhenCorrected() throws {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 0, 100, "本日中に対応できますか。"))
        let row = try XCTUnwrap(t.segments.last)
        let snapshot = try XCTUnwrap(ReplySnapshot(row: row, replies: ReplyPolicy.fallback(for: row.japanese), source: "固定句库"))
        var pin = ReplyPin(); pin.pin(snapshot)
        _ = t.accept(event(id, 100, 200, "次の話題", false))
        XCTAssertEqual(pin.visible(current: nil), snapshot)
        _ = t.accept(event(id, 100, 200, "次の話題です。"))
        pin.reconcile(t.segments)
        XCTAssertEqual(pin.visible(current: nil), snapshot)
        _ = t.accept(event(id, 0, 100, "本日中に対応は不要です。"))
        pin.reconcile(t.segments)
        XCTAssertNil(pin.snapshot)
    }
    func testPinnedReplySurvivesLongHistoryAndExplicitReset() throws {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 0, 100, "確認できますか。"))
        let row = try XCTUnwrap(t.segments.last)
        let snapshot = try XCTUnwrap(ReplySnapshot(row: row, replies: ReplyPolicy.fallback(for: row.japanese), source: "固定句库"))
        var pin = ReplyPin(); pin.pin(snapshot)
        pin.clear(); XCTAssertNil(pin.snapshot); pin.pin(snapshot)
        for i in 1...100 { _ = t.accept(event(id, Int64(i*100), Int64((i+1)*100), "報告です。")) }
        pin.reconcile(t.segments)
        XCTAssertEqual(pin.snapshot, snapshot)
        XCTAssertEqual(t.segments.count, 101)
        t.clear(); pin.reconcile(t.segments)
        XCTAssertNil(pin.snapshot)
    }
    func testPreviewTranslationRevisionAndSessionIsolation() throws {
        var preview = PreviewTranslation(); let id = UUID()
        XCTAssertTrue(preview.revise(session: id, japanese: "本日中に対応"))
        let old = try XCTUnwrap(preview.token)
        XCTAssertTrue(preview.begin(old)); XCTAssertFalse(preview.begin(old))
        XCTAssertFalse(preview.revise(session: id, japanese: old.japanese))
        XCTAssertTrue(preview.revise(session: id, japanese: "本日中に対応できません"))
        let current = try XCTUnwrap(preview.token)
        XCTAssertFalse(preview.complete(old, chinese: "今天能处理")); XCTAssertNil(preview.chinese)
        XCTAssertTrue(preview.begin(current)); XCTAssertTrue(preview.complete(current, chinese: "今天不能处理"))
        XCTAssertFalse(preview.complete(current, chinese: "错误"))
        preview.clear(); XCTAssertFalse(preview.complete(current, chinese: "迟到"))
        XCTAssertTrue(preview.revise(session: UUID(), japanese: current.japanese))
        XCTAssertNotEqual(preview.token, current)
    }
    func testITGlossaryIsBoundedAndDoesNotRewrite() {
        let text = "影響調査と単体テスト、改修と工数、進捗を確認します。"
        XCTAssertEqual(ITGlossary.matches(in: text).map(\.term), ["影響調査", "単体テスト", "改修", "工数"])
        XCTAssertEqual(ITGlossary.matches(in: text, limit: 1).first?.meaning, "影响范围调查")
        XCTAssertTrue(ITGlossary.matches(in: "おはようございます").isEmpty)
        XCTAssertTrue(ITGlossary.matches(in: text, limit: 0).isEmpty)
    }

    func testLandscapeLayoutPolicy() {
        XCTAssertFalse(MeetingLayoutPolicy.usesLandscape(width: 430, height: 820))
        XCTAssertTrue(MeetingLayoutPolicy.usesLandscape(width: 850, height: 390))
        XCTAssertFalse(MeetingLayoutPolicy.usesLandscape(width: 430, height: 210))
    }
    func testHistoryFollowingDoesNotResumeWithoutExplicitAction() {
        var state = HistoryFollowState()
        XCTAssertTrue(state.following)
        state.userScrolled()
        XCTAssertFalse(state.following)
        var transcript = Transcript(); let session = transcript.begin()
        for index in 0..<25 {
            _ = transcript.accept(event(session, Int64(index*10), Int64(index*10+10), "字幕"))
        }
        XCTAssertEqual(transcript.segments.count, 25)
        XCTAssertFalse(state.following)
        state.goToLatest(); XCTAssertTrue(state.following)
        state.userScrolled(); state.reset(); XCTAssertTrue(state.following)
    }
}
