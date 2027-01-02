import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class AudioInputPolicyTests: XCTestCase {
    func testGainIsAttenuationOnlyAndDeviceGainIsOptIn() {
        XCTAssertEqual(InputGain().scale, 1)
        XCTAssertEqual(InputGain(reductionDB: -8).scale, 1)
        XCTAssertEqual(InputGain(reductionDB: 20).scale, 0.1, accuracy: 0.00001)
        XCTAssertEqual(InputGain(reductionDB: 100).scale, 0.01, accuracy: 0.00001)
        XCTAssertNil(InputGain().device)
        XCTAssertNil(InputGain(device: .nan).device)
        XCTAssertNil(InputGain(device: 2).device)
        XCTAssertEqual(InputGain(device: 0).device, 0)
    }

    func testFullScaleMustBeConsecutiveOnSameChannelAndRail() {
        var detector = FullScaleDetector()
        detector.prepare(channels: 2)
        XCTAssertFalse(detector.observe(1, channel: 0))
        XCTAssertFalse(detector.observe(1, channel: 1))
        XCTAssertFalse(detector.observe(1, channel: 0))
        XCTAssertFalse(detector.observe(-1, channel: 0))
        XCTAssertFalse(detector.observe(-1, channel: 0))
        XCTAssertTrue(detector.observe(-1, channel: 0))
        XCTAssertFalse(detector.observe(0, channel: 0))
        XCTAssertFalse(detector.observe(-1, channel: 0))
        XCTAssertFalse(detector.observe(1, channel: 1))
        XCTAssertTrue(detector.observe(32767.0 / 32768, channel: 1))
    }

    func testPeakAndClipRiskExpireIndependentlyAfterTenSeconds() {
        var window = PeakWindow()
        window.record(peak: -12, risk: false, now: 0)
        window.record(peak: 0, risk: true, now: 0.01)
        window.record(peak: 0, risk: false, now: 1)
        window.record(peak: -10, risk: false, now: 2)
        window.record(peak: -15, risk: false, now: 10)
        XCTAssertTrue(window.atRisk)
        window.record(peak: -18, risk: false, now: 10.5)
        XCTAssertFalse(window.atRisk)
        XCTAssertEqual(window.peakDB, 0)
        window.record(peak: -22, risk: false, now: 11)
        XCTAssertEqual(window.peakDB, -10)
        window.record(peak: -22, risk: false, now: 12)
        XCTAssertEqual(window.peakDB, -15)
    }

    private func port(_ type: AudioPort, _ id: String = "A") -> AudioPortInfo {
        AudioPortInfo(name: "Same name", rawType: "fixture", type: type, uid: id)
    }

    func testRememberedGainIsScopedToValidExternalUIDAndPort() throws {
        let suite = "gain-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func store(_ device: AudioPortInfo) -> WiredGainStore? {
            WiredGainStore(device: device, defaults: defaults) { $0.base64EncodedString() }
        }
        XCTAssertNil(store(port(.builtIn)))
        XCTAssertNil(store(port(.unsupported)))
        XCTAssertNil(store(port(.line, " ")))
        let first = try XCTUnwrap(store(port(.usb)))
        let second = try XCTUnwrap(store(port(.usb, "B")))
        XCTAssertTrue(first.load().remember)
        XCTAssertNil(first.load().gain)
        let gain = InputGain(device: 0.3, reductionDB: 8)
        first.save(gain, remember: true)
        let renamed = AudioPortInfo(name: "Renamed", rawType: "fixture", type: .usb, uid: "A")
        XCTAssertEqual(store(renamed)?.load().gain, gain)
        XCTAssertNil(store(port(.line))?.load().gain)
        XCTAssertNil(second.load().gain)
        second.save(InputGain(reductionDB: 12), remember: true)
        first.save(gain, remember: false)
        XCTAssertFalse(try XCTUnwrap(store(renamed)).load().remember)
        XCTAssertNil(first.load().gain)
        first.save(gain, remember: true)
        first.save(InputGain(), remember: true)
        XCTAssertNil(first.load().gain)
        XCTAssertTrue(first.load().remember)
        XCTAssertEqual(second.load().gain, InputGain(reductionDB: 12))
    }

    func testExternalAlwaysRequiresExplicitChoiceEvenWithOnePort() throws {
        for type in [AudioPort.usb, .headset, .line] {
            let device = port(type)
            let list = AudioInventory(ports: [port(.builtIn, "M"), device])
            XCTAssertEqual(list.resolve(.external, required: nil), .failure(.unconfirmed))
            XCTAssertEqual(list.resolve(.external, required: device.identity), .success(device))
        }
        XCTAssertEqual(InputKind(rawValue: "USB 音频输入"), .external)
    }

    func testMultiplePortsNeedExactSelectionAndDoNotSubstitute() throws {
        let a = port(.usb), b = port(.usb, "B")
        let list = AudioInventory(ports: [a, b])
        XCTAssertEqual(list.resolve(.external, required: nil), .failure(.multiple))
        XCTAssertEqual(list.resolve(.external, required: b.identity), .success(b))
        let changed = AudioInventory(ports: [a, port(.line, "B")])
        XCTAssertEqual(changed.resolve(.external, required: b.identity), .failure(.missingSelection))
        let guardrail = RouteGuard(expected: try XCTUnwrap(b.identity))
        XCTAssertFalse(guardrail.permits(port(.headset, "B").identity))
        XCTAssertFalse(guardrail.permits([try XCTUnwrap(a.identity), try XCTUnwrap(b.identity)]))
        XCTAssertFalse(guardrail.permits(port(.builtIn, "B").identity))
    }

    func testDistinguishesUnavailableUnsupportedAndInvalidInputs() {
        XCTAssertEqual(AudioInventory(ports: nil).issue(for: .external), .unavailable)
        XCTAssertEqual(AudioInventory(ports: []).issue(for: .external), .notDetected)
        XCTAssertEqual(AudioInventory(ports: [port(.builtIn)]).issue(for: .external), .notDetected)
        XCTAssertEqual(AudioInventory(ports: [port(.unsupported)]).issue(for: .external), .unsupported)
        for uid in ["", "  ", "\n"] {
            XCTAssertEqual(AudioInventory(ports: [port(.usb, uid)]).issue(for: .external), .invalidUID)
        }
        let duplicate = AudioInventory(ports: [port(.headset), port(.usb)])
        XCTAssertEqual(duplicate.issue(for: .external), .duplicateUID)
        XCTAssertEqual(duplicate.resolve(.external, required: port(.usb).identity), .failure(.duplicateUID))
    }

    func testBuiltInRemainsIndependentOfWiredChoice() {
        let mic = port(.builtIn, "M")
        let list = AudioInventory(ports: [mic, port(.usb)])
        XCTAssertEqual(list.resolve(.microphone, required: nil), .success(mic))
        XCTAssertEqual(list.resolve(.external, required: mic.identity), .failure(.missingSelection))
        XCTAssertEqual(list.resolve(.microphone, required: port(.usb).identity), .failure(.missingSelection))
    }

    #if !SWIFT_PACKAGE
    @MainActor func testBoundedWaitHandlesDelayedEnumerationAndRoute() async throws {
        let device = port(.line)
        let rule = RouteGuard(expected: try XCTUnwrap(device.identity))
        var checks = 0
        let result = try await InputWait.until(timeoutMS: 2000, intervalMS: 200, sleep: { _ in }) {
            checks += 1
            let list = AudioInventory(ports: checks < 3 ? [] : [device])
            return list.resolve(.external, required: device.identity)
        }
        XCTAssertEqual(result, device)
        XCTAssertEqual(checks, 3)
        var routes = [port(.builtIn), device]
        let matched: AudioPortInfo = try await InputWait.until(timeoutMS: 2000, intervalMS: 100, sleep: { _ in }) {
            let current = routes.removeFirst()
            return rule.permits(current.identity) ? Result.success(current) : .failure(.routeTimeout)
        }
        XCTAssertEqual(matched, device)
        XCTAssertTrue(routes.isEmpty)
    }

    @MainActor func testTimeoutAndCancellationCannotAdmitOldRoute() async {
        var checks = 0
        do {
            let _: Bool = try await InputWait.until(timeoutMS: 2000, intervalMS: 100, sleep: { _ in }) {
                checks += 1
                return .failure(.routeTimeout)
            }
            XCTFail("unexpected success")
        } catch { XCTAssertEqual(error as? AudioInputIssue, .routeTimeout) }
        XCTAssertEqual(checks, 21)
        checks = 0
        do {
            let _: Bool = try await InputWait.until(timeoutMS: 2000, intervalMS: 200, sleep: { _ in throw CancellationError() }) {
                checks += 1
                return .failure(.notDetected)
            }
            XCTFail("unexpected success")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(checks, 1)
    }
    #endif
}
