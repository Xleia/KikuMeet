import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class CoreTests: XCTestCase {
    func testCorrectRestoreAndRejectStaleTranslation() throws {
        var t = Transcript(); let id = t.begin()
        let first = try XCTUnwrap(t.accept(event(id, 0, 200, "利率")))
        let row = try XCTUnwrap(t.segments.first)
        XCTAssertNil(t.correct(row, to: "   "))
        XCTAssertNil(t.correct(row, to: row.japanese))
        let updated = try XCTUnwrap(t.correct(row, to: "リリース"))
        XCTAssertFalse(t.complete(first, .translated("利率")))
        XCTAssertNil(t.correct(row, to: "古い"))
        XCTAssertTrue(t.complete(updated, .translated("发布")))
        let lines = SavedMeeting.finalLines(t.segments)
        XCTAssertEqual(lines.first?.japanese, "リリース")
        XCTAssertEqual(lines.first?.chinese, "发布")
        XCTAssertEqual(MeetingDigest.sources(lines).first?.japanese, "リリース")
        let export = MeetingExport(lines: lines, startedAt: Date())
        for format in MeetingExport.Format.allCases {
            let file = try XCTUnwrap(export.render(format, parts: [.japanese, .chinese]))
            XCTAssertTrue(file.contains("リリース"))
            XCTAssertTrue(file.contains("发布"))
            XCTAssertFalse(file.contains("利率"))
        }
        t.stop()
        let corrected = try XCTUnwrap(t.segments.first)
        XCTAssertEqual(corrected.originalJapanese, "利率")
        t.resumeTextWork()
        let restored = try XCTUnwrap(t.correct(corrected, to: "利率"))
        XCTAssertNil(t.segments.first?.originalJapanese)
        XCTAssertNil(SavedMeeting.finalLines(t.segments).first?.chinese)
        XCTAssertFalse(t.complete(updated, .translated("过期")))
        XCTAssertTrue(t.complete(restored, .translated("利率")))
        XCTAssertEqual(lines.first?.chinese, "发布")
        XCTAssertNil(t.accept(event(id, 200, 300, "旧回调")))
    }

    func testSlidingFinalKeepsVerifiedTailAndExistingTranslation() throws {
        var t = Transcript(); let id = t.begin()
        let first = try XCTUnwrap(t.accept(event(id, 0, 500, "5時までに")))
        XCTAssertTrue(t.complete(first, .translated("5 点前")))
        let tail = try XCTUnwrap(t.accept(event(id, 100, 800, "5時までに共有してください。")))
        XCTAssertEqual(t.segments.map(\.japanese), ["5時までに", "共有してください。"])
        XCTAssertEqual(t.row(for: tail)?.span.start, 500)
        XCTAssertEqual(t.leadingChinese, "5 点前")
        XCTAssertEqual(t.events.finalCallbacks, 2)
    }
    func testWideRevisionProtectsEditedSpanAndSurfacesConflict() throws {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 0, 50, "利率"))
        let target = try XCTUnwrap(t.segments.first)
        _ = t.correct(target, to: "リリース")
        _ = t.accept(event(id, 50, 100, "します"))
        XCTAssertNil(t.accept(event(id, 0, 130, "利率しますか")))
        XCTAssertEqual(t.segments.map(\.japanese), ["リリース","します"])
        XCTAssertEqual(t.segments.first?.recognitionConflict, "利率しますか")
        XCTAssertNil(t.accept(event(id, 0, 50, "利率")))
        t.clear()
        XCTAssertTrue(t.segments.isEmpty)
    }

    func testTranslationAndSafeContinuations() {
        XCTAssertLessThan(CaptionLanguageRules.previewDelayMS("本日は行いません。"),
                          CaptionLanguageRules.previewDelayMS("本日は行いませ"))
        XCTAssertEqual(CaptionLanguageRules.translationInput("ええと、今日はまだリリースしません。"), "今日はまだリリースしません。")
        XCTAssertEqual(CaptionLanguageRules.translationInput("ええと、"), "ええと、")
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 0, 500_000, "佐藤さん、"))
        _ = t.accept(event(id, 600_000, 900_000, "5時までに"))
        XCTAssertEqual(t.leadingContext, "佐藤さん、")
        _ = t.accept(event(id, 910_000, 1_200_000, "共有してください。"))
        XCTAssertEqual(t.leadingContext, "佐藤さん、5時までに")
        XCTAssertNil(t.leadingChinese)
        _ = t.accept(event(id, 1_300_000, 1_500_000, "別件ですが、"))
        XCTAssertNil(t.leadingContext)
        t.pauseRecognition()
        let next = UUID()
        t.resumeRecognition(next, elapsed: 1.5)
        _ = t.accept(event(next, 0, 100, "確認します。"))
        XCTAssertNil(t.leadingContext)
    }

    func testRevisionAndSelectionCannotCrossMeetings() throws {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 0, 500, "確認"))
        let draft = try XCTUnwrap(t.segments.last)
        _ = t.accept(event(id, 0, 510, "確認しません"))
        XCTAssertNil(t.correct(draft, to: "確認します"))
        let revised = try XCTUnwrap(t.segments.last)
        let next = t.begin()
        _ = t.accept(event(next, 0, 510, "確認しません"))
        XCTAssertNil(t.correct(revised, to: "確認します"))
        XCTAssertNil(t.accept(event(id, 510, 620, "前の会議")))
        XCTAssertEqual(t.segments.count, 1)
    }

    func testConservativeLocalCandidates() throws {
        let text = "新システムの利率について確認します"
        let hit = try XCTUnwrap(CaptionSuggestions.find(in: text, custom: []).first)
        XCTAssertEqual(hit.replacement, "リリース")
        XCTAssertEqual(hit.preview, "新システムのリリースについて確認します")
        XCTAssertEqual(hit.meaning, "发布")
        XCTAssertTrue(CaptionSuggestions.find(in: "預金の利率を確認します", custom: []).isEmpty)
        let off = GlossaryEntry(term: "リリース", reading: "", meaning: "发布", showInCaptions: false)
        XCTAssertTrue(CaptionSuggestions.find(in: text, custom: [off]).isEmpty)
        XCTAssertTrue(CaptionSuggestions.find(in: text, custom: [off], alternatives: [hit.preview]).isEmpty)
        XCTAssertEqual(CaptionSuggestions.find(in: "システムの利率と利率", custom: []).map(\.preview),
                       ["システムのリリースと利率","システムの利率とリリース"])
        let item = GlossaryEntry(term: "デプロイ", reading: "デプロイ", meaning: "部署", aliases: "デプロィ")
        XCTAssertEqual(CaptionSuggestions.find(in: "デプロィ", custom: [item]).first?.preview, "デプロイ")
    }

    func testReleaseHomophonesAndDraftKeepOtherChanges() throws {
        let original = "浸水システムのリ率について確認します"
        let first = try XCTUnwrap(CaptionSuggestions.find(in: original, custom: []).first)
        XCTAssertEqual(first.preview, "浸水システムのリリースについて確認します")
        let second = try XCTUnwrap(CaptionSuggestions.find(in: first.preview, custom: [], context: "旧システムから移行").first)
        XCTAssertEqual(second.preview, "新システムのリリースについて確認します")
        XCTAssertTrue(CaptionSuggestions.find(in: "銀行システムで預金の利率を確認します", custom: [],
                                             alternatives: ["銀行システムで預金のリリースを確認します"]).isEmpty)
    }

    func testApplicationSystemCandidatesAndGuardrails() throws {
        for heard in ["人生", "浸水", "人経", "修正"] {
            let original = heard + "システムのリリークについて確認します"
            let release = try XCTUnwrap(CaptionSuggestions.find(in: original, custom: []).first)
            XCTAssertEqual(release.preview, heard + "システムのリリースについて確認します")
            let neutral = CaptionSuggestions.find(in: release.preview, custom: [])
            XCTAssertEqual(Set(neutral.prefix(2).map(\.replacement)), ["申請システム", "新システム"])
            let options = CaptionSuggestions.find(in: release.preview, custom: [], context: "登録画面の保存ボタン")
            XCTAssertEqual(options.first?.preview, "申請システムのリリースについて確認します")
            XCTAssertEqual(options.first?.meaning, "申请系统")
        }
        let disabled = GlossaryEntry(term: "申請システム", reading: "", meaning: "申请系统", showInCaptions: false)
        XCTAssertFalse(CaptionSuggestions.find(in: "人生システムの利率", custom: [disabled]).contains { $0.replacement == disabled.term })
        XCTAssertEqual(CaptionSuggestions.find(in: "人経システムのよりスについて", custom: []).first?.replacement, "リリース")
        XCTAssertFalse(CaptionSuggestions.find(in: "システムのよりスムーズな動作", custom: []).contains { $0.replacement == "リリース" })
        for heard in ["3体テスト", "単体セット"] {
            XCTAssertEqual(CaptionSuggestions.find(in: "修正と" + heard, custom: []).first?.preview, "修正と単体テスト")
        }
        XCTAssertFalse(CaptionSuggestions.find(in: "修正と13体テスト", custom: []).contains { $0.replacement == "単体テスト" })
        XCTAssertEqual(CaptionLanguageRules.naturalChinese("请求系统的释放", source: "申請システムのリリース"), "申请系统的发布")
        XCTAssertEqual(CaptionLanguageRules.naturalChinese("请求系统", source: "要求システム"), "请求系统")
    }

    func testOnlyLocalizedGlossaryAlternativeCanBeOffered() {
        let text = "明日は青空で確認します"
        let term = GlossaryEntry(term: "青葉環境", reading: "", meaning: "测试环境")
        let alt = "明日は青葉環境で確認します"
        let offered = CaptionSuggestions.find(in: text, custom: [term],
            alternatives: ["今日は青葉環境で確認します", alt, alt])
        XCTAssertEqual(offered.map(\.preview), [alt])
        XCTAssertEqual(offered.first?.heard, "青空")
        XCTAssertTrue(CaptionSuggestions.find(in: "明日は5時で確認します", custom: [term], alternatives: [alt]).isEmpty)
        XCTAssertTrue(CaptionSuggestions.find(in: "明日は田中さんで確認します", custom: [term], alternatives: [alt]).isEmpty)
    }

    func testAlternativesStayOutOfFinalTextAndExpireOnRevision() throws {
        var t = Transcript(); let id = t.begin()
        var input = event(id, 0, 800, "調査中")
        input.alternatives = ["", "調査中", "照合中"]
        let key = try XCTUnwrap(t.accept(input))
        XCTAssertEqual(t.row(for: key)?.alternatives, ["照合中"])
        XCTAssertEqual(SavedMeeting.finalLines(t.segments).map(\.japanese), ["調査中"])
        _ = t.accept(event(id, 0, 800, "確認中"))
        XCTAssertEqual(t.segments.first?.alternatives, [])
        _ = t.accept(input)
        let row = try XCTUnwrap(t.segments.first)
        XCTAssertNotNil(t.correct(row, to: "照合中"))
        XCTAssertEqual(t.segments.first?.alternatives, [])
    }

    func testRollingWindowIncludesOnlyNewTailAcrossEditedRows() throws {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 0, 800, "利率。"))
        let first = try XCTUnwrap(t.segments.first)
        let fixed = try XCTUnwrap(t.correct(first, to: "リリース。"))
        XCTAssertTrue(t.complete(fixed, .translated("发布。")))
        _ = t.accept(event(id, 800, 1500, "5時までに"))
        let window = "利率。5時までに共有してください。"
        _ = t.accept(event(id, 10, 2500, window, false))
        XCTAssertEqual(t.provisional, "共有してください。")
        let tail = try XCTUnwrap(t.accept(event(id, 10, 2500, window)))
        XCTAssertEqual(t.row(for: tail)?.span, AudioSpan(start: 1500, end: 2500))
        XCTAssertTrue(t.provisional.isEmpty)
        XCTAssertEqual(t.segments.map(\.japanese), ["リリース。","5時までに","共有してください。"])
        XCTAssertEqual(t.segments.first?.translation, .translated("发布。"))
        XCTAssertNil(t.accept(event(id, 10, 2500, window)))
        XCTAssertEqual(t.segments.count, 3)
        XCTAssertNil(t.segments.first?.recognitionConflict)
    }

    func testTinyBoundaryOverlapRequiresCompleteIndependentUtterance() throws {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 0, 1_000_000, "終わりました。"))
        XCTAssertNil(t.accept(event(id, 960_000, 2_000_000, "ましたが、")))
        XCTAssertNil(t.accept(event(id, 800_000, 2_000_000, "別の話です。")))
        let next = try XCTUnwrap(t.accept(event(id, 960_000, 2_000_000, "影響調査はまだです。")))
        XCTAssertEqual(t.row(for: next)?.span.start, 1_000_000)
        XCTAssertEqual(t.segments.count, 2)
    }

    func testLocalChinesePolishRequiresSourceEvidence() {
        XCTAssertEqual(CaptionLanguageRules.naturalChinese("新系统的释放和单体测试", source: "新システムのリリースと単体テスト"),
                       "新系统的发布和单元测试")
        XCTAssertEqual(CaptionLanguageRules.naturalChinese("今天还不释放。", source: "今日はまだリリースしません。"),
                       "今天暂不发布。")
        XCTAssertEqual(CaptionLanguageRules.naturalChinese("请在5点前分享调查途中的经过。", source: "5時までに調査の途中経過を共有してください。"),
                       "请在5点前分享调查进展。")
        XCTAssertEqual(CaptionLanguageRules.naturalChinese("系统的利率", source: "システムの利率"), "系统的利率")
        XCTAssertEqual(CaptionLanguageRules.naturalChinese("不会释放系统内存", source: "システムのメモリをリリースしません"),
                       "不会释放系统内存")
    }

    private func event(_ id: UUID, _ start: Int64, _ end: Int64, _ text: String, _ final: Bool = true) -> RecognitionEvent {
        .init(session: id, span: .init(start: start, end: end), text: text, final: final)
    }
    func testAssemblePracticeSplitsBeforeTranslationWithoutInventingWords() {
        let groups = [["申", "請システムの", "利", "率", "について始めましょう", "。"],
                      ["5時まで", "に調", "査の途中経過を共有してくださ", "い。"],
                      ["影", "響", "調査はまだ終わっていませ", "ん。"],
                      ["保", "存ボタンを ", "2", "回押すと同じ申請が 2件登録されるんで", "す。"]]
        var t = Transcript(), buffer = CaptionAssembler()
        let id = t.begin()
        var start: Int64 = 0
        for parts in groups {
            for (i, text) in parts.enumerated() {
                let ready = buffer.accept(event(id, start, start + 250_000, text))
                XCTAssertEqual(ready.count, i == parts.count - 1 ? 1 : 0)
                for final in ready { XCTAssertNotNil(t.accept(final)) }
                start += 270_000
            }
        }
        XCTAssertNil(buffer.flush())
        XCTAssertEqual(buffer.callbacks, groups.flatMap { $0 }.count)
        XCTAssertEqual(t.segments.map(\.japanese), groups.map { $0.joined() })
        XCTAssertEqual(t.events.acceptedFinals, 4)
    }

    func testJoinedPartReplayRevisionAndManualProtection() throws {
        var t = Transcript(), buffer = CaptionAssembler()
        let id = t.begin()
        let head = event(id, 0, 200, "新")
        XCTAssertTrue(buffer.accept(head).isEmpty)
        let joined = try XCTUnwrap(buffer.accept(event(id, 200, 600, "システムです。")).first)
        let old = try XCTUnwrap(t.accept(joined))
        XCTAssertNil(t.accept(head))
        XCTAssertEqual(t.row(for: old)?.japanese, "新システムです。")
        let token = try XCTUnwrap(t.accept(event(id, 0, 200, "現行")))
        XCTAssertEqual(t.row(for: token)?.japanese, "現行システムです。")
        XCTAssertFalse(t.complete(old, .translated("旧译")))
        let row = try XCTUnwrap(t.row(for: token))
        XCTAssertNotNil(t.correct(row, to: "申請システムです。"))
        XCTAssertNil(t.accept(head))
        XCTAssertEqual(t.segments.first?.japanese, "申請システムです。")
        XCTAssertEqual(t.segments.first?.recognitionConflict, "新システムです。")
    }

    func testAssemblyBoundariesAndLocalContext() throws {
        var t = Transcript(), buffer = CaptionAssembler()
        let id = t.begin(), other = UUID()
        XCTAssertTrue(buffer.accept(event(id, 0, 200, "確認")).isEmpty)
        XCTAssertEqual(buffer.accept(event(id, 200, 300, "仮", false)).first?.final, false)
        XCTAssertEqual(buffer.accept(event(id, 200, 400, "確認")).first?.text, "確認")
        XCTAssertEqual(buffer.accept(event(id, 400, 800, "別件です。")).map(\.text), ["確認", "別件です。"])
        XCTAssertTrue(buffer.accept(event(id, 800, 900, "保留")).isEmpty)
        XCTAssertEqual(buffer.accept(event(id, 501_000, 502_000, "登録画面")).first?.text, "保留")
        XCTAssertEqual(buffer.accept(event(other, 0, 150, "別")).map(\.text), ["登録画面"])
        XCTAssertEqual(buffer.flush()?.text, "別")
        XCTAssertTrue(buffer.accept(event(other, 200, 400, "元")).isEmpty)
        XCTAssertEqual(buffer.accept(event(other, 250, 600, "重複")).map(\.text), ["元", "重複"])
        XCTAssertNil(buffer.flush())
        _ = t.accept(event(id, 0, 100, "人生システム"))
        let row = try XCTUnwrap(t.segments.first)
        _ = t.accept(event(id, 100, 200, "申請"))
        t.pauseRecognition(); t.resumeRecognition(other, elapsed: 1)
        _ = t.accept(event(other, 0, 500, "移行"))
        XCTAssertEqual(t.nearbyJapanese(for: row), "申請")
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
    func testAdjacentOlderPreviewCannotOverwriteOrRevokeNewerText() {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 100, 200, "新しい発言です", false))
        _ = t.accept(event(id, 0, 100, "古い発言です", false))
        XCTAssertEqual(t.provisional, "新しい発言です")
        _ = t.accept(event(id, 0, 100, "", false))
        XCTAssertEqual(t.provisional, "新しい発言です")
        _ = t.accept(event(id, 110, 210, "内容を修正", false))
        XCTAssertEqual(t.provisional, "内容を修正")
        _ = t.accept(event(id, 110, 210, "", false))
        XCTAssertEqual(t.provisional, "")
    }
    func testTranslationRetryKeepsCurrentQuestionButRejectsEarlierAttempts() throws {
        var t = Transcript(); let id = t.begin()
        let original = try XCTUnwrap(t.accept(event(id, 0, 100, "確認できますか？")))
        let question = try XCTUnwrap(t.latestSource)
        XCTAssertTrue(t.complete(original, .failed("unavailable")))
        let retry = try XCTUnwrap(t.retry(original.segment))
        XCTAssertEqual(t.latestSource, question)
        XCTAssertEqual(retry.revision, original.revision)
        XCTAssertFalse(t.complete(original, .translated("旧")))
        XCTAssertTrue(t.complete(retry, .failed("retry")))
        let second = try XCTUnwrap(t.retry(original.segment))
        XCTAssertFalse(t.complete(retry, .translated("旧")))
        XCTAssertEqual(t.latestSource, question)
        let corrected = try XCTUnwrap(t.accept(event(id, 0, 100, "再確認できますか？")))
        XCTAssertNotEqual(t.latestSource, question)
        XCTAssertFalse(t.complete(second, .translated("旧")))
        XCTAssertTrue(t.complete(corrected, .translated("能再次确认吗？")))
        let correctedSource = try XCTUnwrap(t.latestSource)
        _ = t.accept(event(id, 100, 200, "次の発言"))
        XCTAssertNotEqual(t.latestSource, correctedSource)
        t.stop()
        XCTAssertNil(t.latestSource)
    }
    func testFinalDecisionsExplainHistoryAndInvalidation() throws {
        var t = Transcript(); let id = t.begin()
        let first = t.ingest(event(id, 0, 100, "一"))
        let a = try XCTUnwrap(first.translation)
        XCTAssertTrue(first.latestChanged)
        XCTAssertFalse(first.invalidatesWork)
        _ = t.ingest(event(id, 100, 200, "二"))
        let replay = t.ingest(event(id, 0, 100, "一"))
        XCTAssertNil(replay.translation)
        XCTAssertFalse(replay.latestChanged)
        let merged = t.ingest(event(id, 0, 200, "一、二"))
        XCTAssertTrue(merged.invalidatesWork)
        XCTAssertTrue(merged.latestChanged)
        XCTAssertFalse(t.matches(a))
        XCTAssertEqual(t.events.finalCallbacks, 4)
        XCTAssertEqual(t.events.acceptedFinals, 3)
        XCTAssertEqual(t.events.insertions, 2)
        XCTAssertEqual(t.events.replays, 1)
        XCTAssertEqual(t.events.replacements, 1)
        XCTAssertEqual(t.events.removedRows, 2)
        XCTAssertEqual(t.segments.count, 1)
        _ = t.ingest(event(id, 300, 400, "三"))
        let late = t.ingest(event(id, 200, 300, "補足"))
        XCTAssertFalse(late.latestChanged)
        XCTAssertFalse(late.invalidatesWork)
        let correction = t.ingest(event(id, 0, 200, "修正"))
        XCTAssertTrue(correction.invalidatesWork)
        XCTAssertFalse(correction.latestChanged)
        _ = t.ingest(event(id, 150, 250, "曖昧"))
        _ = t.ingest(event(id, 400, 450, "  "))
        _ = t.ingest(event(UUID(), 0, 100, "旧会話"))
        _ = t.ingest(event(id, 0, 0, "無効"))
        XCTAssertEqual(t.events.revisions, 1)
        XCTAssertEqual(t.events.ambiguousFinals, 1)
        XCTAssertEqual(t.events.emptyFinals, 1)
        XCTAssertEqual(t.events.acceptedFinals, 6)
        XCTAssertEqual(t.events.finalCallbacks, 9)
        XCTAssertEqual(t.segments.count, 3)
        t.stop()
        XCTAssertEqual(t.events.finalCallbacks, 9)
        _ = t.begin()
        XCTAssertEqual(t.events.finalCallbacks, 0)
        XCTAssertEqual(t.events.removedRows, 0)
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
        pin.reconcile(t)
        XCTAssertEqual(pin.visible(current: nil), snapshot)
        _ = t.accept(event(id, 0, 100, "本日中に対応は不要です。"))
        pin.reconcile(t)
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
        pin.reconcile(t)
        XCTAssertEqual(pin.snapshot, snapshot)
        XCTAssertEqual(t.segments.count, 101)
        t.clear(); pin.reconcile(t)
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
    func testExpandedReadingKeepsTheSplitHistoryViewport() {
        let portrait = MeetingLayoutPolicy.Split(length: 714, side: false, ratio: 0.55)
        XCTAssertEqual(portrait.pane, 385, accuracy: 0.001)
        let reading = MeetingLayoutPolicy.Split(length: 714, side: false, ratio: 0.55, expanded: true)
        XCTAssertEqual(reading.pane, 178.5)
        XCTAssertEqual(reading.historyPane, portrait.pane)
        XCTAssertEqual(reading.bar, 0)

        // With little room, the editor minimum constrains the normal split.
        let wide = MeetingLayoutPolicy.Split(length: 714, side: true, ratio: 0.68)
        XCTAssertEqual(wide.pane, 406)
        let enlarged = MeetingLayoutPolicy.Split(length: 714, side: true, ratio: 0.68, expanded: true)
        XCTAssertEqual(enlarged.historyPane, wide.pane)
        XCTAssertLessThan(enlarged.pane, wide.pane)
    }
    func testKeyboardTakesPriorityOverExpandedReading() {
        let typing = MeetingLayoutPolicy.Split(length: 210, side: false, ratio: 0.55,
                                                expanded: true, keyboardEditorHeight: 82)
        XCTAssertEqual(typing.pane, 128)
        XCTAssertEqual(typing.bar, 0)
        XCTAssertEqual(typing.historyPane, 0)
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

    func testLatencyWindowBoundedAndPercentiles() throws {
        var window = LatencyWindow()
        XCTAssertNil(window.mean)
        XCTAssertNil(window.percentile(0.95))
        for value in 1...300 { window.add(Double(value)) }
        window.add(-1); window.add(.infinity); window.add(.nan)
        XCTAssertEqual(window.totalCount, 300)
        XCTAssertEqual(window.samples.count, 256)
        XCTAssertEqual(window.samples.first, 45)
        XCTAssertEqual(try XCTUnwrap(window.mean), 172.5, accuracy: 0.001)
        XCTAssertEqual(window.percentile(0.50), 172)
        XCTAssertEqual(window.percentile(0.95), 288)
        XCTAssertNil(window.percentile(1.1))
    }
    func testRecognitionCountersDistinguishReplayAndNewSession() throws {
        var t = Transcript(); let id = t.begin()
        _ = t.accept(event(id, 0, 500_000, "調査", false), elapsed: 0.6)
        _ = t.accept(event(id, 0, 1_000_000, "影響調査"), elapsed: 1.3)
        _ = t.accept(event(id, 0, 1_000_000, "影響調査"), elapsed: 1.4)
        _ = t.accept(event(UUID(), 1_000_000, 2_000_000, "古い"), elapsed: 2.4)
        XCTAssertEqual(t.events.volatileCallbacks, 1)
        XCTAssertEqual(t.events.finalCallbacks, 2)
        XCTAssertEqual(t.events.acceptedFinals, 1)
        XCTAssertEqual(t.events.latestAudioEnd, 1)
        XCTAssertEqual(t.events.latestCallbackAt, 1.4)
        XCTAssertEqual(try XCTUnwrap(t.timing.finalLatency.mean), 300, accuracy: 0.001)
        XCTAssertEqual(t.segments.count, 1)
        t.stop(); XCTAssertEqual(t.events.finalCallbacks, 2)
        _ = t.begin(); XCTAssertEqual(t.events.finalCallbacks, 0)
    }
    func testTranslationQueueFIFOAndConcurrency() {
        let session = UUID()
        let tokens = (0..<5).map { _ in WorkToken(session: session, segment: UUID(), revision: 0, attempt: 0) }
        var queue = TranslationWorkQueue()
        for token in tokens { XCTAssertTrue(queue.enqueue(token)) }
        XCTAssertFalse(queue.enqueue(tokens[0]))
        XCTAssertEqual(queue.next(), tokens[0]); XCTAssertEqual(queue.next(), tokens[1])
        XCTAssertNil(queue.next())
        XCTAssertFalse(queue.enqueue(tokens[0]))
        queue.discardPending(keeping: { $0 != tokens[2] })
        // Cancellation has not completed; there is still no active slot.
        XCTAssertNil(queue.next())
        queue.finish(tokens[0])
        XCTAssertEqual(queue.next(), tokens[3])
        XCTAssertEqual(queue.pending, [tokens[4]])
        queue.clearPending()
        XCTAssertFalse(queue.isEmpty)
        queue.finish(tokens[1]); queue.finish(tokens[3])
        XCTAssertTrue(queue.isEmpty)
    }
    func testAudioMetricsUseFramesAndSampledQuietDuration() throws {
        var a = AudioMetrics()
        a.recordInput(frames: 4800, rate: 48000)
        a.recordInput(frames: 4800, rate: 48000)
        a.recordSubmitted(frames: 1600, rate: 16000)
        a.recordInput(frames: 10, rate: 0)
        XCTAssertEqual(a.buffers, 2)
        XCTAssertEqual(a.inputSeconds, 0.2, accuracy: 0.0001)
        XCTAssertEqual(a.submittedSeconds, 0.1, accuracy: 0.0001)
        a.sample(rms: -65, peak: -52, uptime: 10)
        a.sample(rms: -62, peak: -48, uptime: 13.5)
        XCTAssertEqual(a.quietSeconds, 3.5, accuracy: 0.001)
        a.sample(rms: -12, peak: -0.5, uptime: 14)
        XCTAssertEqual(a.quietSeconds, 0)
        XCTAssertEqual(a.nearClipSamples, 1)
        XCTAssertEqual(a.peakDB, -0.5)
        XCTAssertEqual(a.sampledAt, 14)
    }
    func testCustomGlossaryValidationAndRoundTrip() throws {
        let invalid = GlossaryEntry(term: "  ", reading: "", meaning: "invalid")
        let custom = GlossaryEntry(term: " 影響調査 ", reading: " えいきょうちょうさ ", meaning: "自定义释义")
        let other = GlossaryEntry(term: "API", reading: "", meaning: "接口")
        XCTAssertNil(ITGlossary.normalized(invalid))
        let data = try XCTUnwrap(ITGlossary.encode([invalid, custom, other]))
        let decoded = ITGlossary.decode(data)
        XCTAssertEqual(decoded.map(\.term), ["影響調査", "API"])
        XCTAssertEqual(ITGlossary.matches(in: "影響調査とAPI", custom: decoded).map(\.meaning), ["自定义释义", "接口"])
        XCTAssertEqual(ITGlossary.combined(custom: decoded).filter { $0.term == "影響調査" }.count, 1)
        XCTAssertEqual(ITGlossary.matches(in: "影響調査").first?.meaning, "影响范围调查")
        XCTAssertTrue(ITGlossary.decode(Data([255])).isEmpty)
        let many = (0..<110).map { GlossaryEntry(term: "語\($0)", reading: "", meaning: "词") }
        XCTAssertEqual(ITGlossary.sanitize(many).count, 100)
    }
    func testRequestPoliteVariantsKeepConditionalReply() {
        for suffix in ["いただけますでしょうか", "頂けませんか", "いただけますか"] {
            let text = "明日の午前中までにもう一度確認\(suffix)？"
            XCTAssertEqual(ReplyPolicy.classify(text), .request)
            XCTAssertEqual(ReplyPolicy.fallback(for: text).map(\.id), ["c3", "y3", "n3"])
        }
        XCTAssertEqual(ReplyPolicy.classify("確認はまだ終わっていません。"), .statement)
    }
    func testHistoryNearBottomDoesNotSuspendFollow() {
        var state = HistoryFollowState()
        state.userMoved(distanceFromBottom: 4)
        state.userMoved(distanceFromBottom: 24)
        XCTAssertTrue(state.following)
        state.userMoved(distanceFromBottom: 25)
        XCTAssertFalse(state.following)
        state.userMoved(distanceFromBottom: 0)
        XCTAssertFalse(state.following)
        state.goToLatest()
        XCTAssertTrue(state.following)
    }

    func testLongMeetingOutOfOrderCompletionAndReplacement() throws {
        var t = Transcript()
        let id = t.begin()
        var tokens: [WorkToken] = []
        for i in 1...5_000 {
            let start = Int64(i * 10)
            tokens.append(try XCTUnwrap(t.accept(event(id, start, start + 10, "行\(i)"))))
        }
        let first = try XCTUnwrap(t.accept(event(id, 0, 10, "先頭")))
        let merged = try XCTUnwrap(t.accept(event(id, 20, 50, "統合")))
        XCTAssertFalse(t.matches(tokens[1]))
        XCTAssertNil(t.row(for: tokens[3]))
        XCTAssertFalse(t.complete(tokens[2], .translated("旧")))
        XCTAssertTrue(t.complete(merged, .translated("合并")))
        XCTAssertTrue(t.complete(first, .failed("retry")))
        let retry = try XCTUnwrap(t.retry(first.segment))
        XCTAssertFalse(t.complete(first, .translated("旧")))
        XCTAssertTrue(t.complete(retry, .translated("首行")))
        for i in tokens.indices.reversed() where !(1...3).contains(i) {
            XCTAssertEqual(t.row(for: tokens[i])?.japanese, "行\(i+1)")
            XCTAssertTrue(t.complete(tokens[i], .translated("译\(i+1)")))
        }
        XCTAssertEqual(t.segments.count, 4_999)
        XCTAssertEqual(t.segments[2].translation, .translated("合并"))
        XCTAssertEqual(t.segments.last?.translation, .translated("译5000"))
        t.clear()
        t.resumeTextWork()
        XCTAssertNil(t.retry(first.segment))
        XCTAssertNil(t.row(for: merged))
    }

    func testTranslationBacklogSurvivesCompactionCancellationAndRestart() throws {
        var queue = TranslationWorkQueue()
        let id = UUID()
        let tokens = (0..<5_000).map { _ in WorkToken(session: id, segment: UUID(), revision: 0, attempt: 0) }
        for token in tokens { XCTAssertTrue(queue.enqueue(token)) }
        for token in tokens.prefix(3000) {
            XCTAssertEqual(queue.next(), token)
            queue.finish(token)
        }
        XCTAssertFalse(queue.enqueue(tokens[4000]))
        queue.discardPending { $0 != tokens[3000] }
        XCTAssertTrue(queue.enqueue(tokens[3000]))
        XCTAssertEqual(queue.next(), tokens[3001])
        XCTAssertEqual(queue.next(), tokens[3002])
        queue.clearPending()
        XCTAssertTrue(queue.enqueue(tokens[4000]))
        XCTAssertNil(queue.next())
        queue.finish(tokens[3001])
        XCTAssertEqual(queue.next(), tokens[4000])
        queue.finish(tokens[3002])
        queue.finish(tokens[4000])
        XCTAssertTrue(queue.isEmpty)
    }
}
