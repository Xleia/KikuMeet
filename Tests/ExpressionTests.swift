import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class ExpressionTests: XCTestCase {
    func testAddressIsExplicitHTTPSAndPreservesPrefix() throws {
        for bad in ["http://example.com/v1", "https://key@example.com", "https://example.com?key=a",
                    "https://example.com/#secret", "file:///tmp", "", "https://a.example/../other"] {
            XCTAssertThrowsError(try RelayAddress(bad), bad)
        }
        let a = try RelayAddress(" https://api.example.com/team/v1/ ")
        XCTAssertEqual(a.url("chat/completions").absoluteString, "https://api.example.com/team/v1/chat/completions")
        XCTAssertEqual(a, try RelayAddress("https://api.example.com/team/v1"))
        XCTAssertNotEqual(a, try RelayAddress("https://api.example.com/other/v1"))
    }

    func testWireFormatsOnlyContainExplicitInput() throws {
        let phrase = ExpressionRequest(input: "还剩两项", style: .natural, previous: nil, edit: nil)
        for mode in [WireAPI.chat, .responses] {
            let body = try RelayPayload.encode(phrase, model: "test", api: mode)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "test")
            XCTAssertNil(json["tools"])
            XCTAssertEqual(json["messages"] != nil, mode == .chat)
            XCTAssertEqual(json["input"] != nil, mode == .responses)
            if mode == .responses { XCTAssertEqual(json["store"] as? Bool, false) }
            XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("还剩两项"))
        }
    }

    func testBothResponseFormatsAndRejectedFragments() throws {
        let chat = #"{"choices":[{"finish_reason":"stop","message":{"content":"未定です。"}}]}"#
        let response = #"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"未定です。"}]}]}"#
        XCTAssertEqual(try RelayPayload.decode(Data(chat.utf8), api: .chat), "未定です。")
        XCTAssertEqual(try RelayPayload.decode(Data(response.utf8), api: .responses), "未定です。")
        for bad in [chat.replacingOccurrences(of: "stop", with: "length"),
                    chat.replacingOccurrences(of: "未定です。", with: ""),
                    chat.replacingOccurrences(of: "未定です。", with: "Here is your answer"),
                    chat.replacingOccurrences(of: "未定です。", with: "可能です"),
                    chat.replacingOccurrences(of: "content", with: "refusal")] {
            XCTAssertThrowsError(try RelayPayload.decode(Data(bad.utf8), api: .chat))
        }
        for bad in [response.replacingOccurrences(of: "completed", with: "incomplete"),
                    response.replacingOccurrences(of: #""content":["#, with: #""content":[{"type":"output_text"},"#),
                    response.replacingOccurrences(of: "output_text", with: "refusal")] {
            XCTAssertThrowsError(try RelayPayload.decode(Data(bad.utf8), api: .responses))
        }
    }

    func testHistoryRewritesDoNotChangeSourceOrMixGenerations() {
        var log = ExpressionLog()
        let original = ExpressionVersion(text: "確認します。", local: false, seconds: 1)
        let edit = ExpressionVersion(text: "確認いたします。", local: false, seconds: 2)
        log.append(original, input: "确认", rewriting: false)
        log.append(edit, input: "确认", rewriting: true)
        XCTAssertEqual(log.history.count, 1)
        XCTAssertEqual(log.current?.version.id, edit.id)
        log.undo()
        XCTAssertEqual(log.current?.version, original)
        let shorter = ExpressionVersion(text: "見ます。", local: false, seconds: 1)
        log.append(shorter, input: "确认", rewriting: true)
        log.undo()
        XCTAssertEqual(log.current?.version, original)
        log.append(edit, input: "再确认", rewriting: false)
        XCTAssertEqual(log.history.count, 2)
        XCTAssertEqual(log.history.last?.input, "确认")
        log = ExpressionLog()
        XCTAssertNil(log.current)
    }

    func testReaderBreaksAtSentencesNotNumbers() {
        XCTAssertEqual(ReadingLines.split("残りは1.5日です。確認しますか？\nはい。"), ["残りは1.5日です。","確認しますか？","はい。"])
        XCTAssertEqual(ReadingLines.split(""), [])
    }
}
