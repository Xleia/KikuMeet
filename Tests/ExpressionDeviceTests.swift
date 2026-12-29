#if !SWIFT_PACKAGE
import XCTest
@testable import Asakai

final class ExpressionDeviceTests: XCTestCase {
    @MainActor private func makeWriter(_ services: ExpressionServices, enabled: Bool = true) -> ExpressionModel {
        let name = "ExpressionTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        let writer = ExpressionModel(services: services, defaults: defaults)
        writer.apply(ExpressionConfig(enabled: enabled))
        return writer
    }

    @MainActor func testManualSubmitAndDuplicateSuppression() async throws {
        let writer = makeWriter(ExpressionServices(generate: { request, _, speed in
            XCTAssertEqual(request.input, "还剩两项")
            XCTAssertEqual(request.style, .natural)
            XCTAssertEqual(speed, .balanced)
            return request.edit == .polite ? "残りは2件でございます。" : "残りは2件です。"
        }))
        writer.draft = "  "
        XCTAssertNil(writer.submit())
        writer.draft = "还剩两项"
        XCTAssertFalse(writer.working)
        let first = try XCTUnwrap(writer.submit())
        XCTAssertNil(writer.submit())
        await first.value
        let original = try XCTUnwrap(writer.current)
        await writer.submit(.polite)?.value
        XCTAssertEqual(writer.current?.version.text, "残りは2件でございます。")
        writer.undo()
        XCTAssertEqual(writer.current?.version, original.version)
        writer.favorite(original)
        writer.reset()
        XCTAssertFalse(writer.hasWork)
        XCTAssertNil(writer.current)
        let saved = try XCTUnwrap(writer.favorites.first)
        XCTAssertEqual(saved.versions.count, 1)
        writer.restore(saved)
        XCTAssertEqual(writer.draft, "还剩两项")
        writer.favorite(saved)
        XCTAssertTrue(writer.favorites.isEmpty)
    }

    @MainActor func testFailureKeepsPreviousWhenLocalUnavailable() async {
        let writer = makeWriter(ExpressionServices(generate: { request, _, _ in
            if request.input == "确认" { return "確認します。" }
            throw ExpressionFailure.credential
        }, translate: { _ in throw ExpressionFailure.resource }))
        writer.draft = "确认"
        await writer.submit()?.value
        writer.draft = "未定"
        await writer.submit()?.value
        XCTAssertEqual(writer.current?.version.text, "確認します。")
        XCTAssertTrue(writer.showOld)
        XCTAssertTrue(writer.note?.contains("密钥") == true)
        XCTAssertFalse(writer.working)
    }

    @MainActor func testCancelledRequestsCannotReplaceNewResultOrRepopulateAfterReset() async {
        let writer = makeWriter(ExpressionServices(generate: { request, _, _ in
            if request.input == "旧" { try? await Task.sleep(for: .milliseconds(30)) }
            return request.input + "です。"
        }, translate: { _ in "回退です。" }))
        writer.draft = "旧"
        let old = writer.submit()
        await Task.yield()
        writer.draft = "新"
        await writer.submit()?.value
        await old?.value
        XCTAssertEqual(writer.current?.version.text, "新です。")
        writer.draft = "旧"
        let delayed = writer.submit()
        writer.reset()
        await delayed?.value
        XCTAssertTrue(writer.log.history.isEmpty)
    }

    @MainActor func testTimeoutAndDisabledServiceUseLocalOnly() async {
        let writer = makeWriter(ExpressionServices(generate: { _, _, _ in
            try await Task.sleep(for: .seconds(30))
            return "遅いです。"
        }, translate: { _ in "翻訳です。" }))
        writer.apply(ExpressionConfig(enabled: true, timeout: 1))
        writer.draft = "翻译"
        await writer.submit()?.value
        XCTAssertEqual(writer.current?.version.local, true)
        XCTAssertTrue(writer.note?.contains("超时") == true)
        writer.apply(ExpressionConfig())
        writer.draft = "本地"
        await writer.submit()?.value
        XCTAssertEqual(writer.current?.version.text, "翻訳です。")
        XCTAssertNil(writer.note)
        XCTAssertNil(writer.submit(.shorten))
    }

    func testReadingPreservesWhitespacePunctuationAndMixedInput() {
        for value in ["今日の確認です。", "API v1.5 を確認します。\n残りは2件です。", "テスト 📝"] {
            XCTAssertEqual(ReadingUnit.units(value).map(\.word).joined(), value)
        }
    }
}
#endif
