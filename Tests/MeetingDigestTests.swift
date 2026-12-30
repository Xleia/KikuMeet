import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class MeetingDigestTests: XCTestCase {
    private func line(_ text: String, _ translation: String? = nil) -> SavedMeeting.Line {
        .init(startUS: 12_000_000, japanese: text, chinese: translation)
    }

    func testMultipleSentencesKeepSourceAndDoNotBorrowOwner() {
        let source = MeetingDigest.sources([line("田中さん、明日の17時までにログを確認してください。資料の更新もお願いします。")])
        let items = MeetingDigest.extract(source)
        XCTAssertEqual(items.map(\.kind), [.task, .task])
        XCTAssertEqual(items.map(\.source.line), [0, 0])
        XCTAssertEqual(items[0].source.startUS, 12_000_000)
        XCTAssertEqual(items[0].owner, "田中さん")
        XCTAssertEqual(items[0].deadline, "明日の17時まで")
        XCTAssertNil(items[1].owner)
        XCTAssertNil(items[1].deadline)
    }

    func testNegativeQuestionAndCancellationAreNotTasksOrDone() {
        for text in ["修正は完了していません。", "確認しないでください。", "修正は不要です。",
                     "もう完了しましたか？", "対応をお願いしますか。", "確認する予定でしたが中止です。"] {
            let source = MeetingDigest.sources([line(text)])
            for kind in [MeetingDigest.Kind.done, .task] {
                let items = MeetingDigest.extract(source, proposals: [.init(id: 1, kind: kind, text: "已确认")])
                XCTAssertFalse(items.contains { $0.kind == .task || $0.kind == .done }, text)
            }
        }
    }

    func testSummaryGroupsAndTranslationFallback() {
        let source = MeetingDigest.sources([line("検証が完了しました。", "验证已完成。"), line("実装中です。"),
                                            line("障害が発生しています。"), line("遅延の恐れがあります。"),
                                            line("担当は未定です。"), line("おはようございます。")])
        let items = MeetingDigest.extract(source)
        XCTAssertEqual(items.map(\.kind), [.done, .progress, .issue, .risk, .open])
        XCTAssertEqual(items.first?.text, "验证已完成。")
        XCTAssertTrue(items.allSatisfy { !$0.generated })
    }

    func testModelMustCiteLocalChunkAndKeepNumbers() {
        let source = MeetingDigest.sources([line("テストは50件完了しました。"), line("資料を確認してください。")])
        let results = MeetingDigest.extract(source, proposals: [
            .init(id: 0, kind: .risk, text: "无效来源"), .init(id: 3, kind: .issue, text: "不存在"),
            .init(id: 1, kind: .done, text: "完成了80项"), .init(id: 1, kind: .done, text: "完成了50项测试"),
            .init(id: 1, kind: .done, text: "重复的50项测试")
        ])
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.first?.text, "完成了50项测试")
        XCTAssertTrue(results.first?.generated == true)
        XCTAssertEqual(results.last?.kind, .task)
        XCTAssertNil(results.last?.owner)
        XCTAssertNil(results.last?.deadline)
    }

    func testNoInferredDeadlineOrOwnerFromRecipientOrUncertainty() {
        let lines = [line("山田さんに資料を送ってください。"), line("期限は未定ですが、ログを確認してください。")]
        let items = MeetingDigest.extract(MeetingDigest.sources(lines))
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.allSatisfy { $0.owner == nil && $0.deadline == nil })
    }

    func testCommitmentPreservesRelativeWeekAndRejectsGreetings() {
        let lines = [line("鈴木さんが来週の金曜日の午後3時までに資料を共有します。"),
                     line("よろしくお願いします。"), line("処理に問題はありません。")]
        let items = MeetingDigest.extract(MeetingDigest.sources(lines))
        XCTAssertEqual(items.filter { $0.kind == .task }.count, 1)
        XCTAssertEqual(items.first?.deadline, "来週の金曜日の午後3時まで")
        XCTAssertEqual(items.first?.owner, "鈴木さん")
        XCTAssertFalse(items.contains { $0.kind == .issue })
    }

    func testAllSourcesSurviveBatchingIncludingOversizedSentence() {
        let huge = String(repeating: "テスト", count: 600) + "完了しました。"
        let rows = (0..<50).map { line("資料\($0)を確認してください。") } + [line(huge), line("確認中です。")]
        let source = MeetingDigest.sources(rows)
        let batches = MeetingDigest.batches(source)
        XCTAssertEqual(batches.flatMap { $0 }.map(\.id), Array(1...52))
        XCTAssertTrue(batches.contains { $0.count == 1 && $0[0].japanese == huge })
        XCTAssertTrue(batches.allSatisfy { $0.count <= 12 })
        let last = MeetingDigest.extract(batches.last!, proposals: [.init(id: 1, kind: .task, text: "无效")])
        XCTAssertEqual(last.first?.kind, .progress)
        XCTAssertFalse(last[0].generated)
    }

    func testChineseMeetingDateIsIndependentOfDeviceLanguage() {
        let date = Date(timeIntervalSince1970: 0)
        let value = MeetingDate.text(date, timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(value, "1970年1月1日 00:00")
    }

    func testDuplicateIncidentAndNegations() {
        let source = MeetingDigest.sources([
            line("保存ボタンを2回押すと同じ申請が2件登録されるんです。"),
            line("重複登録が発生しています。"), line("二重登録は発生していません。"),
            line("重複登録を防止する予定です。"), line("二重登録の修正が完了しました。")
        ])
        XCTAssertEqual(MeetingDigest.extract(source).map(\.kind), [.issue, .issue, .open, .open, .done])
    }

    func testDictationWithMissingCommaOrIsolatedNameAndDeadline() {
        for separator in ["、", "。", " ", ""] {
            let input = "佐藤さん\(separator)5時までに調査の途中経過を共有してください。"
            let items = MeetingDigest.extract(MeetingDigest.sources([line(input)]))
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?.owner, "佐藤さん", input)
            XCTAssertEqual(items.first?.deadline, "5時まで")
        }
        let example = line("佐藤さん調査の途中経過を共有してください。")
        XCTAssertEqual(MeetingDigest.extract(MeetingDigest.sources([example])).first?.owner, "佐藤さん")
        let polite = line("今日の夕方までに途中経過を共有していただけますか。")
        XCTAssertEqual(MeetingDigest.extract(MeetingDigest.sources([polite])).first?.deadline, "今日の夕方まで")
    }

    func testDoNotAssignToCompanionsTitlesOrAnotherCaption() {
        let rows = [line("田中さんと一緒に確認します。"), line("社長さん 5時までに共有してください。"),
                    line("佐藤さん。"), line("資料を共有してください。"), line("鈴木さんに連絡してください。"),
                    line("佐藤さん。田中さんに資料を送ってください。"), line("確認をお願いします。")]
        let items = MeetingDigest.extract(MeetingDigest.sources(rows))
        XCTAssertEqual(items.count, 6)
        XCTAssertTrue(items.allSatisfy { $0.kind == .task && $0.owner == nil })
    }

    func testServiceSnapshotRequiresEnabledHTTPSAndEffectiveModel() throws {
        var config = ExpressionConfig()
        config.endpoint = "https://example.invalid/v1/"
        config.balanced = "default"
        XCTAssertNil(DigestService(config, speed: .fast))
        config.enabled = true
        let service = try XCTUnwrap(DigestService(config, speed: .fast))
        XCTAssertEqual(service.address.base.absoluteString, "https://example.invalid/v1")
        XCTAssertEqual(service.model, "default")
        config.balanced = ""
        XCTAssertNil(DigestService(config, speed: .balanced))
        config.fast = "quick"
        config.endpoint = "http://example.invalid"
        XCTAssertNil(DigestService(config, speed: .fast))
    }

    func testRelayOnlySendsNumberedJapaneseAndUsesBothProtocols() throws {
        let sources = MeetingDigest.sources([line("実装が完了しました。", "禁止外发的译文")])
        for api in [WireAPI.chat, .responses] {
            let encoded = try DigestService.encode(sources, model: "model", api: api)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            let chat = body["messages"] as? [[String: String]]
            let input = try XCTUnwrap(body["input"] as? String ?? chat?.last?["content"])
            let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [[String: Any]])
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(Set(rows[0].keys), ["id", "japanese"])
            XCTAssertEqual(rows[0]["japanese"] as? String, sources[0].japanese)
            XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("禁止外发"))
            XCTAssertEqual(body["model"] as? String, "model")
            if api == .responses { XCTAssertEqual(body["store"] as? Bool, false) }
            let points = #"{"points":[{"sourceID":1,"category":"已完成","headline":"已完成实现"}]}"#
            let envelope: [String: Any]
            if api == .chat {
                envelope = ["choices": [["finish_reason": "stop", "message": ["content": points]]]]
            } else {
                let part = ["type": "output_text", "text": points]
                envelope = ["status": "completed", "output": [["type": "message", "content": [part]]]]
            }
            let data = try JSONSerialization.data(withJSONObject: envelope)
            let proposals = try DigestService.decode(data, api: api, sources: sources)
            XCTAssertEqual(MeetingDigest.extract(sources, proposals: proposals).first?.text, "已完成实现")
        }
    }

    func testMalformedOrCrossBatchOutputFailsClosed() throws {
        let sources = MeetingDigest.sources([line("確認中です。")])
        for value in ["not JSON", #"{"points":[{"sourceID":2,"category":"问题","headline":"越界"}]}"#,
                      #"{"points":[{"sourceID":1,"category":"未知","headline":"虚构"}]}"#] {
            let choice: [String: Any] = ["finish_reason": "stop", "message": ["content": value]]
            let data = try JSONSerialization.data(withJSONObject: ["choices": [choice]])
            XCTAssertThrowsError(try DigestService.decode(data, api: .chat, sources: sources))
        }
    }
}
