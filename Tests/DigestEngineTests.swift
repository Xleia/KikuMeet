#if !SWIFT_PACKAGE
import XCTest
@testable import Asakai

/// No Apple Intelligence availability or network access required.
final class DigestEngineTests: XCTestCase {
    private enum TestError: Error { case unavailable }
    private let example = SavedMeeting.Line(startUS: 0, japanese: "実装が完了しました。", chinese: "实现已完成。")

    func testRulesModeNeverCallsGenerator() async throws {
        let result = try await DigestEngine.run(lines: [example], useAI: false, generate: { _ in
            XCTFail("local extract must not invoke the model")
            return []
        }, progress: { _, _ in })
        XCTAssertEqual(result.items.first?.text, "实现已完成。")
        XCTAssertEqual(result.items.first?.generated, false)
        XCTAssertEqual(result.fallbackBatches, 0)
    }

    func testBatchFailureDoesNotDiscardLaterModelSummary() async throws {
        let result = try await DigestEngine.run(lines: Array(repeating: example, count: 13), useAI: true,
                                                generate: { sources in
            if sources.first?.id == 1 { throw TestError.unavailable }
            return [.init(id: 13, kind: .done, text: "已完成实现")]
        }, progress: { _, _ in })
        XCTAssertEqual(result.fallbackBatches, 1)
        XCTAssertEqual(result.items.count, 13)
        XCTAssertEqual(result.items.last?.text, "已完成实现")
        XCTAssertTrue(result.items.last?.generated == true)
    }

    func testCancellationIsNotTreatedAsModelFailure() async throws {
        do {
            _ = try await DigestEngine.run(lines: [example], useAI: true,
                                           generate: { _ in throw CancellationError() }, progress: { _, _ in })
            XCTFail("cancelled work should not yield a summary")
        } catch is CancellationError {}
    }

    func testOverlongSourceUsesFullLocalText() async throws {
        let text = String(repeating: "コード", count: 800) + "を確認してください。"
        let long = SavedMeeting.Line(startUS: 0, japanese: text, chinese: nil)
        let result = try await DigestEngine.run(lines: [long], useAI: true, generate: { _ in
            XCTFail("oversized source must not be truncated and sent to the model")
            return []
        }, progress: { _, _ in })
        XCTAssertEqual(result.fallbackBatches, 1)
        XCTAssertEqual(result.items.first?.text, text)
    }
}
#endif
