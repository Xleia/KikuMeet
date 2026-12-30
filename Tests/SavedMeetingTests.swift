import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class SavedMeetingTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    func testOnlyFinalsAndSuccessfulTranslationsRoundTrip() throws {
        var source = Transcript()
        let id = source.begin()
        func event(_ start: Int64, _ text: String, final: Bool = true) -> RecognitionEvent {
            .init(session: id, span: .init(start: start, end: start + 100), text: text, final: final)
        }
        _ = source.accept(event(0, "保留しない", final: false))
        XCTAssertNil(SavedMeeting(id: id, startedAt: date, title: "", segments: source.segments))
        let first = try XCTUnwrap(source.accept(event(0, "確認します")))
        let next = try XCTUnwrap(source.accept(event(100, "次の作業")))
        XCTAssertTrue(source.complete(first, .translated("确认一下")))
        XCTAssertTrue(source.complete(next, .failed("PRIVATE_ERROR")))
        _ = source.accept(event(200, "未翻訳"))
        _ = source.accept(event(300, "PRIVATE_DRAFT", final: false))
        source.stop()
        let value = try XCTUnwrap(SavedMeeting(id: id, startedAt: date, title: "  ", segments: source.segments))
        source.clear()
        XCTAssertEqual(value.title, "未命名会议")
        XCTAssertEqual(value.lines.map(\.startUS), [0, 100, 200])
        XCTAssertEqual(value.lines.map(\.chinese), ["确认一下", nil, nil])
        let data = try JSONEncoder().encode(value)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("PRIVATE_"))
        XCTAssertEqual(try JSONDecoder().decode(SavedMeeting.self, from: data), value)
    }

    func testSearchUsesStartDayAndBilingualTerms() throws {
        let row = Segment(id: UUID(), span: .init(start: 0, end: 1), japanese: "API の修正", revision: 1,
                          translation: .translated("接口修复"))
        let entry = try XCTUnwrap(SavedMeeting(id: UUID(), startedAt: date, title: " 朝会 ", segments: [row]))
        XCTAssertEqual(entry.title, "朝会")
        for term in ["", " 朝会 ", "api", "修正", "接口"] {
            XCTAssertTrue(entry.matches(term, day: date))
        }
        XCTAssertFalse(entry.matches("未命中", day: nil))
        XCTAssertFalse(entry.matches("接口", day: date.addingTimeInterval(172800)))
    }
}
