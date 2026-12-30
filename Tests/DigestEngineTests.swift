#if !SWIFT_PACKAGE
import XCTest
@testable import Asakai

/// No Apple Intelligence availability or network access required.
final class DigestEngineTests: XCTestCase {
    private enum TestError: Error { case unavailable }
    private let example = SavedMeeting.Line(startUS: 0, japanese: "実装が完了しました。", chinese: "实现已完成。")

    func testRulesModeNeverCallsGenerator() async throws {
        let result = try await DigestEngine.run(lines: [example], mode: .rules, generate: { _ in
            XCTFail("local extract must not invoke the model")
            return []
        }, relay: { _, _ in
            XCTFail("no relay in rules mode")
            return []
        }, progress: { _, _ in })
        XCTAssertEqual(result.items.first?.text, "实现已完成。")
        XCTAssertEqual(result.items.first?.generated, false)
        XCTAssertEqual(result.fallbackBatches, 0)
    }

    func testBatchFailureDoesNotDiscardLaterModelSummary() async throws {
        let result = try await DigestEngine.run(lines: Array(repeating: example, count: 13), mode: .apple,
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
            _ = try await DigestEngine.run(lines: [example], mode: .apple,
                                           generate: { _ in throw CancellationError() }, progress: { _, _ in })
            XCTFail("cancelled work should not yield a summary")
        } catch is CancellationError {}
    }

    func testOverlongSourceUsesFullLocalText() async throws {
        let text = String(repeating: "コード", count: 800) + "を確認してください。"
        let long = SavedMeeting.Line(startUS: 0, japanese: text, chinese: nil)
        let result = try await DigestEngine.run(lines: [long], mode: .apple, generate: { _ in
            XCTFail("oversized source must not be truncated and sent to the model")
            return []
        }, progress: { _, _ in })
        XCTAssertEqual(result.fallbackBatches, 1)
        XCTAssertEqual(result.items.first?.text, text)
    }

    func testConfirmedRelayStopsAfterFailureAndKeepsFirstBatch() async throws {
        let config = ExpressionConfig(enabled: true, endpoint: "https://example.invalid", quality: "demo")
        let service = try XCTUnwrap(DigestService(config, speed: .quality))
        let result = try await DigestEngine.run(lines: Array(repeating: example, count: 25), mode: .relay(service),
                                               generate: { _ in XCTFail("unexpected Apple model"); return [] },
                                               relay: { batch, snapshot in
            XCTAssertEqual(snapshot, service)
            if batch.first?.id == 1 { return [.init(id: 1, kind: .done, text: "实现完成")] }
            XCTAssertEqual(batch.first?.id, 13, "no third request after failure")
            throw ExpressionFailure.timeout
        }, progress: { _, _ in })
        XCTAssertEqual(result.items.count, 25)
        XCTAssertEqual(result.items.first?.text, "实现完成")
        XCTAssertEqual(result.fallbackBatches, 2)
        XCTAssertEqual(result.relayFailure, ExpressionFailure.timeout.localizedDescription)
    }

    func testCancelledRelayDoesNotStartRemainingBatches() async throws {
        let config = ExpressionConfig(enabled: true, endpoint: "https://example.invalid", balanced: "demo")
        let service = try XCTUnwrap(DigestService(config, speed: .balanced))
        do {
            _ = try await DigestEngine.run(lines: Array(repeating: example, count: 15), mode: .relay(service),
                                           relay: { _, _ in throw CancellationError() }, progress: { _, _ in })
            XCTFail("cancelled external work must not produce a digest")
        } catch is CancellationError {}
    }
}
#endif
