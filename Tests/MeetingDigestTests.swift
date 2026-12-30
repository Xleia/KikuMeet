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
}
