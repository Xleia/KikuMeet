import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class MeetingLifecycleTests: XCTestCase {
    private func event(_ run: UUID, _ text: String = "確認します", final: Bool = true) -> RecognitionEvent {
        .init(session: run, span: .init(start: 0, end: 1_000_000), text: text, final: final)
    }

    func testRestartAtZeroPreservesFinalsAndTranslationTokens() throws {
        var rows = Transcript()
        let first = rows.begin(), second = UUID()
        let original = try XCTUnwrap(rows.accept(event(first), elapsed: 1.2))
        rows.pauseRecognition()
        XCTAssertNil(rows.accept(event(first, "遅延")))
        rows.resumeRecognition(second, elapsed: 3)
        XCTAssertNil(rows.accept(event(first, "遅延")))
        let next = try XCTUnwrap(rows.accept(event(second), elapsed: 4.25))
        XCTAssertEqual(next.session, original.session)
        XCTAssertNotEqual(next.segment, original.segment)
        XCTAssertTrue(rows.complete(original, .translated("我会确认")))
        XCTAssertEqual(rows.segments.map(\.span.start), [0, 3_000_000])
        XCTAssertEqual(rows.events.finalCallbacks, 2)
        XCTAssertEqual(rows.timing.finalLagMS, 250)
        XCTAssertEqual(rows.events.latestAudioEnd, 4)
        rows.stop()
        XCTAssertFalse(rows.complete(next, .translated("过期")))
        rows.resumeRecognition(UUID(), elapsed: 5)
        XCTAssertNil(rows.session)
    }

    func testOffsetCannotRevisePriorRowsOrOverflow() {
        var rows = Transcript()
        let first = rows.begin(), second = UUID()
        _ = rows.accept(event(first))
        rows.pauseRecognition()
        rows.resumeRecognition(second, elapsed: 0.1)
        _ = rows.accept(event(second, "別の話題"))
        XCTAssertEqual(rows.segments.map(\.span.start), [0, 1_000_000])
        XCTAssertNil(rows.accept(.init(session: second, span: .init(start: 0, end: .max), text: "無効", final: true)))
        XCTAssertEqual(rows.events.finalCallbacks, 2)
    }

    func testInterruptedPreviewStaysOutOfFinalsAndLatency() throws {
        var rows = Transcript(), timeline = MeetingTimeline()
        let first = rows.begin(), second = UUID()
        timeline.start(at: 12)
        _ = rows.accept(event(first, "まだ", final: false), elapsed: 1)
        var preview = PreviewTranslation()
        preview.revise(session: first, japanese: rows.provisional)
        let key = try XCTUnwrap(preview.token)
        XCTAssertTrue(preview.begin(key))
        XCTAssertTrue(preview.complete(key, chinese: "还没"))
        timeline.pause(at: 14, reason: "中断", transcript: rows, preview: preview)
        preview.clear()
        XCTAssertEqual(timeline.markers(after: nil).first?.previewChinese, "还没")
        rows.pauseRecognition()
        timeline.pause(at: 15, reason: nil, transcript: rows)
        XCTAssertEqual(timeline.pauseCount, 1)
        XCTAssertEqual(timeline.markers(after: nil).first?.unfinished, "まだ")
        XCTAssertEqual(timeline.captionMarkers(after: nil, ended: false).map(\.unfinished), ["まだ"])
        XCTAssertEqual(timeline.markers(after: nil).first?.elapsed, 2)
        XCTAssertTrue(rows.provisional.isEmpty)
        XCTAssertTrue(rows.segments.isEmpty)
        XCTAssertEqual(timeline.elapsed(at: 200), 2)
        timeline.start(at: 200)
        rows.resumeRecognition(second, elapsed: 2)
        _ = rows.accept(event(second, "次", final: false), elapsed: 2.5)
        XCTAssertEqual(rows.timing.previewIntervals.totalCount, 0)
        XCTAssertEqual(timeline.elapsed(at: 201), 3)
    }

    func testRepeatedSilentPausesDoNotCreateCaptionRows() throws {
        var rows = Transcript(), timeline = MeetingTimeline()
        let run = rows.begin()
        for time in [0.0, 10.0, 20.0] {
            timeline.start(at: time)
            timeline.pause(at: time + 2, reason: nil, transcript: rows)
        }
        XCTAssertTrue(timeline.captionMarkers(after: nil, ended: false).isEmpty)
        XCTAssertTrue(timeline.captionMarkers(after: nil, ended: true).isEmpty)
        XCTAssertEqual(timeline.markers(after: nil).count, 3)
        XCTAssertEqual(timeline.pauseCount, 3)
        XCTAssertEqual(timeline.resumeCount, 2)
        XCTAssertEqual(timeline.elapsed(at: 99), 6)

        timeline.start(at: 100)
        let token = try XCTUnwrap(rows.accept(event(run)))
        timeline.pause(at: 102, reason: "音源断开", transcript: rows)
        XCTAssertTrue(timeline.captionMarkers(after: token.segment, ended: false).isEmpty)
        XCTAssertEqual(timeline.captionMarkers(after: token.segment, ended: true).first?.reason, "音源断开")
    }

    func testRepeatedBreaksAndLongSilencesKeepHistoryInOrder() throws {
        var rows = Transcript(), timeline = MeetingTimeline()
        var run = rows.begin()
        for i in 0..<120 {
            let time = Double(i * 100)
            timeline.start(at: time)
            let token = try XCTUnwrap(rows.accept(event(run)))
            timeline.pause(at: time + 30, reason: nil, transcript: rows)
            rows.pauseRecognition()
            XCTAssertTrue(rows.complete(token, .translated("确认")))
            XCTAssertEqual(timeline.markers(after: token.segment).count, 1)
            XCTAssertTrue(timeline.captionMarkers(after: token.segment, ended: false).isEmpty)
            run = UUID()
            rows.resumeRecognition(run, elapsed: timeline.elapsed(at: time + 100))
        }
        XCTAssertEqual(rows.segments.count, 120)
        XCTAssertEqual(rows.segments.last?.span.start, 3_570_000_000)
        XCTAssertEqual(timeline.pauseCount, 120)
        XCTAssertEqual(timeline.elapsed(at: 12_000), 3600)
    }

    func testMetricsAccumulateWithoutCarryingInstantaneousSilence() {
        var prior = AudioMetrics(), current = AudioMetrics()
        prior.recordInput(frames: 100, rate: 100)
        prior.recordSubmitted(frames: 50, rate: 100)
        prior.sample(rms: -65, peak: 0, uptime: 10)
        prior.sample(rms: -65, peak: -45, uptime: 20)
        current.recordInput(frames: 200, rate: 100)
        let total = current.addingTotals(from: prior)
        XCTAssertEqual(total.inputSeconds, 3)
        XCTAssertEqual(total.submittedSeconds, 0.5)
        XCTAssertEqual(total.buffers, 2)
        XCTAssertEqual(total.nearClipSamples, 1)
        XCTAssertEqual(total.quietSeconds, 0)
    }

    #if !SWIFT_PACKAGE
    func testMeetingHeaderClockOnlyOmitsZeroHours() {
        XCTAssertEqual(meetingClockText(0), "00:00")
        XCTAssertEqual(meetingClockText(38), "00:38")
        XCTAssertEqual(meetingClockText(3599.9), "59:59")
        XCTAssertEqual(meetingClockText(3600), "01:00:00")
        XCTAssertEqual(meetingClockText(3661), "01:01:01")
        XCTAssertEqual(clockText(38), "00:00:38")
    }

    private struct TestTranslation: TextTranslationService {
        func translate(_ text: String) async throws -> String { "译 " + text }
    }
    @MainActor private func settle(_ model: MeetingModel) async {
        for _ in 0..<200 {
            if model.phase != .pausing && model.phase != .stopping && model.pendingCount + model.inFlightCount == 0 { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("未能完成收尾或重译")
    }
    @MainActor func testDrainKeepsFinalAndCorrectionStaysTextOnly() async throws {
        let model = MeetingModel(translator: TestTranslation())
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        let id = model.meetingID
        model.startDrain(id, pausing: true) {
            model.receive(self.event(id, "5時までに", final: false))
            model.receive(self.event(id, "5時までに共有してください。"))
        }
        model.stop()
        await settle(model)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(model.authorized)
        let row = try XCTUnwrap(model.transcript.segments.first)
        XCTAssertEqual(row.translation, .translated("译 5時までに共有してください。"))
        XCTAssertTrue(model.correct(row, to: "6時までに共有してください。"))
        await settle(model)
        XCTAssertEqual(model.transcript.segments.first?.translation, .translated("译 6時までに共有してください。"))
        XCTAssertFalse(model.correct(row, to: "古い草稿"))
        XCTAssertFalse(model.assistant.live)
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(model.authorized)
        XCTAssertTrue(model.canSaveMeeting)
    }

    @MainActor func testDrainPublishesJoinedNegationAndUnpunctuatedTail() async throws {
        let model = MeetingModel(translator: TestTranslation())
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        let id = model.meetingID
        model.startDrain(id, pausing: false) {
            model.receive(self.event(id, "まだ終わっていませ"))
            XCTAssertTrue(model.transcript.segments.isEmpty)
            model.receive(.init(session: id, span: .init(start: 1_000_000, end: 1_200_000), text: "ん。", final: true))
            model.receive(.init(session: id, span: .init(start: 1_200_000, end: 1_600_000), text: "続き", final: true))
        }
        await settle(model)
        XCTAssertEqual(model.rawFinalCount, 3)
        XCTAssertEqual(model.transcript.segments.map(\.translation), [.translated("译 まだ終わっていません。"), .translated("译 続き")])
        XCTAssertEqual(model.phase, .idle)
    }

    @MainActor func testDraftSurvivesRecreatedEditorAndBackgroundButNotNewMeeting() async throws {
        var t = Transcript()
        let id = t.begin()
        _ = t.accept(event(id, "人生システム"))
        let row = try XCTUnwrap(t.segments.first)
        let model = MeetingModel(transcript: t)
        model.correction = CaptionDraft(row)
        let draft = try XCTUnwrap(model.correction)
        draft.text = "4320"
        model.background(); model.foreground()
        let reopened = CaptionEditor(model: model, edit: try XCTUnwrap(model.correction))
        XCTAssertEqual(reopened.edit.text, "4320")
        XCTAssertTrue(draft.matches(model.transcript.row(id: row.id)))
        XCTAssertEqual(model.transcript.segments.first?.japanese, row.japanese)
        var changed = row; changed.revision += 1
        XCTAssertFalse(draft.matches(changed))
        model.clear()
        XCTAssertNil(model.correction)
    }

    @MainActor func testDrainTimeoutRejectsLateFinalAndKeepsPause() async {
        let model = MeetingModel(translator: TestTranslation())
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        let id = model.meetingID
        model.startDrain(id, pausing: true, timeout: .milliseconds(15)) {
            try await Task.sleep(for: .seconds(2))
        }
        await settle(model)
        model.receive(event(id, "迟到"))
        XCTAssertTrue(model.transcript.segments.isEmpty)
        XCTAssertEqual(model.phase, .paused)
        XCTAssertEqual(model.timeline.pauseCount, 1)
        XCTAssertNotNil(model.errorMessage)
        model.stop()
        XCTAssertEqual(model.phase, .idle)
    }

    @MainActor func testPausedMeetingKeepsIdentityClockDraftAndPermissions() async {
        var now = 7.0
        let model = MeetingModel(uptime: { now })
        let mic = InputIdentity(uid: "fixture-mic", port: .builtIn)
        let draft = MeetingPreparation(today: "自拟练习")
        model.assistant.save(draft, useBackground: true)
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot(identity: mic) })?.value
        model.writer.draft = "稍后确认"
        let original = model.meetingID, date = model.meetingStartedAt
        model.assistant.supplement = "补充练习"
        model.assistant.setCaptions(true)
        now = 20
        model.pause()
        model.pause()
        now = 70
        XCTAssertEqual(model.phase, .paused)
        XCTAssertTrue(model.busy)
        XCTAssertEqual(model.elapsed, 13)
        model.selectInput(.external)
        XCTAssertEqual(model.kind, .microphone)
        model.authorized = true
        XCTAssertNil(model.start(using: { _ in AudioSnapshot() }))
        let task = model.resume { id in
            XCTAssertNotEqual(id, original)
            return AudioSnapshot(identity: mic)
        }
        XCTAssertEqual(model.phase, .resuming)
        XCTAssertNil(model.resume(using: { _ in AudioSnapshot() }))
        await task?.value
        now = 72
        XCTAssertEqual(model.elapsed, 15)
        XCTAssertEqual(model.phase, .running)
        XCTAssertEqual(model.meetingID, original)
        XCTAssertEqual(model.meetingStartedAt, date)
        XCTAssertEqual(model.transcript.session, original)
        XCTAssertEqual(model.timeline.pauseCount, 1)
        XCTAssertEqual(model.timeline.resumeCount, 1)
        XCTAssertEqual(model.writer.draft, "稍后确认")
        XCTAssertEqual(model.assistant.preparation, draft)
        XCTAssertEqual(model.assistant.supplement, "补充练习")
        XCTAssertTrue(model.assistant.permission.captions)
        XCTAssertTrue(model.assistant.permission.background)
        model.stop()
        now = 100
        XCTAssertEqual(model.elapsed, 15)
        XCTAssertFalse(model.assistant.live)
        XCTAssertNil(model.resume(using: { _ in AudioSnapshot() }))
    }

    @MainActor func testResumeRejectsUnknownAndEmptyDeviceIdentities() async {
        for identity: InputIdentity? in [nil, InputIdentity(uid: "", port: .builtIn)] {
            let model = MeetingModel()
            model.authorized = true
            await model.start(using: { _ in AudioSnapshot(identity: identity) })?.value
            let original = model.meetingID
            model.pause()
            await model.resume(using: { _ in AudioSnapshot(identity: identity) })?.value
            XCTAssertEqual(model.phase, .paused)
            XCTAssertEqual(model.meetingID, original)
            XCTAssertEqual(model.timeline.resumeCount, 0)
            XCTAssertNotNil(model.errorMessage)
            model.stop()
        }
    }

    @MainActor func testFailedAndCancelledResumeRemainPausedUntilSameDeviceOpens() async {
        let model = MeetingModel()
        model.selectInput(.external)
        let usb = InputIdentity(uid: "fixture-usb", port: .usb)
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot(identity: usb) })?.value
        let original = model.meetingID
        model.interrupt(reason: "断开")
        await model.resume(using: { _ in throw AppFailure("未连接") })?.value
        XCTAssertEqual(model.phase, .paused)
        XCTAssertEqual(model.errorMessage, "未连接")
        for device in [InputIdentity(uid: "other", port: .usb), InputIdentity(uid: "mic", port: .builtIn),
                       InputIdentity(uid: "fixture-usb", port: .headset)] {
            await model.resume(using: { _ in AudioSnapshot(identity: device) })?.value
            XCTAssertEqual(model.phase, .paused)
            XCTAssertEqual(model.audio.identity, usb)
        }
        await model.resume(using: { _ in
            model.cancelOpening()
            return AudioSnapshot(identity: usb)
        })?.value
        XCTAssertEqual(model.phase, .paused)
        XCTAssertEqual(model.timeline.pauseCount, 1)
        XCTAssertEqual(model.timeline.markers(after: nil).first?.reason, "断开")
        await model.resume(using: { _ in AudioSnapshot(identity: usb) })?.value
        XCTAssertEqual(model.meetingID, original)
        XCTAssertEqual(model.phase, .running)
        XCTAssertNil(model.errorMessage)
        model.stop()
    }

    @MainActor func testEndingDuringResumeIgnoresLateOpenAndMeterCannotResume() async {
        let model = MeetingModel()
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        model.pause()
        await model.resume(using: { _ in
            model.stop()
            return AudioSnapshot()
        })?.value
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(model.authorized)
        XCTAssertEqual(model.timeline.resumeCount, 0)
        XCTAssertNil(model.transcript.session)
        model.switchMode(.meter)
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        model.background()
        model.foreground()
        XCTAssertEqual(model.phase, .idle)
        XCTAssertNil(model.resume(using: { _ in AudioSnapshot() }))
    }

    @MainActor func testBackgroundQuestionDoesNotGenerateAndCompletedAnswerCanBeRetained() async {
        let suite = "LifecycleTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let services = ExpressionServices(generate: { _, _, _ in "確認します。" })
        let assistant = MeetingAssistant(services: services, defaults: defaults)
        let writer = ExpressionModel(services: services, defaults: defaults)
        writer.apply(ExpressionConfig(enabled: true))
        assistant.began()
        assistant.setAutomatic(true, writer: writer)
        var rows = Transcript()
        let run = rows.begin()
        _ = rows.accept(event(run, "可能ですか。"))
        assistant.received(rows, allowAutomatic: false)
        XCTAssertNotNil(assistant.question)
        XCTAssertFalse(assistant.answering)
        XCTAssertNil(assistant.answer)
        assistant.revoke(keepingAnswer: true)
        await assistant.generateAnswer(writer: writer, transcript: rows)?.value
        assistant.revoke(keepingAnswer: true)
        XCTAssertEqual(assistant.answer, "確認します。")
        XCTAssertEqual(assistant.permission, MeetingPermission())
    }

    @MainActor func testDefaultBackgroundPausesAndForegroundNeverStarts() async {
        let model = MeetingModel()
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        model.background()
        XCTAssertEqual(model.phase, .paused)
        XCTAssertNil(model.resume(using: { _ in AudioSnapshot() }))
        model.foreground()
        XCTAssertEqual(model.phase, .paused)
        await model.resume(using: { _ in
            model.background()
            return AudioSnapshot()
        })?.value
        model.foreground()
        XCTAssertEqual(model.phase, .paused)
        XCTAssertEqual(model.timeline.pauseCount, 1)
        model.stop()
    }

    @MainActor func testBackgroundCancelsPendingExpressionAndPausesAudio() async {
        let suite = "LifecycleTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let services = ExpressionServices(generate: { _, _, _ in
            XCTFail("A queued request should be cancelled before dispatch")
            return "確認します。"
        })
        let model = MeetingModel(defaults: defaults, services: services)
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        model.writer.apply(.init(enabled: true))
        model.writer.draft = "会后确认"
        let job = model.writer.submit()
        XCTAssertTrue(model.writer.working)
        model.background()
        XCTAssertFalse(model.writer.working)
        await job?.value
        XCTAssertEqual(model.phase, .paused)
        XCTAssertEqual(model.writer.draft, "会后确认")
        XCTAssertNil(model.writer.current)
        model.stop()
    }

    @MainActor func testBackgroundRevokesAIAndPreservesDraftUntilNextSuccessfulStart() async {
        let suite = "LifecycleTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MeetingModel(defaults: defaults)
        let writer = model.writer
        model.assistant.save(.init(today: "准备"), useBackground: true)
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        writer.apply(ExpressionConfig(enabled: true))
        model.assistant.setCaptions(true)
        writer.draft = "尚未发送"
        model.conversation.setGrants(speech: true, captions: true)
        model.conversation.edit("未提交的练习")
        XCTAssertTrue(model.conversation.enabled)
        model.assistant.setAutomatic(true, writer: writer)
        XCTAssertTrue(model.assistant.permission.automatic)
        model.background()
        XCTAssertEqual(model.phase, .paused)
        XCTAssertFalse(model.conversation.enabled)
        XCTAssertFalse(model.conversation.captionsAllowed || model.conversation.speechAllowed)
        XCTAssertEqual(model.conversation.page.draft, "未提交的练习")
        XCTAssertEqual(model.assistant.permission, MeetingPermission())
        model.interrupt(reason: "测试中断")
        model.foreground()
        XCTAssertEqual(model.phase, .paused)
        XCTAssertEqual(model.assistant.preparation.today, "准备")
        model.stop()
        XCTAssertEqual(model.timeline.pauseCount, 1)
        let old = model.meetingID
        model.authorized = true
        await model.start(using: { _ in throw AppFailure("失败") })?.value
        XCTAssertEqual(model.meetingID, old)
        XCTAssertEqual(writer.draft, "尚未发送")
        XCTAssertEqual(model.conversation.page.draft, "未提交的练习")
        XCTAssertEqual(model.timeline.pauseCount, 1)
        model.authorized = true
        await model.start(using: { _ in AudioSnapshot() })?.value
        XCTAssertNotEqual(model.meetingID, old)
        XCTAssertTrue(writer.draft.isEmpty)
        XCTAssertTrue(model.conversation.page.draft.isEmpty)
        XCTAssertFalse(model.conversation.captionsAllowed || model.conversation.speechAllowed)
        XCTAssertEqual(model.timeline.pauseCount, 0)
        writer.draft = "新会议"
        model.clear()
        XCTAssertTrue(writer.draft.isEmpty)
        XCTAssertNil(model.meetingStartedAt)
        XCTAssertNil(model.transcript.session)
    }
    #endif
}
