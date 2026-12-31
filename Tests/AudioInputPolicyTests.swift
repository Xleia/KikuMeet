import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
@testable import Asakai
#endif

final class AudioInputPolicyTests: XCTestCase {
    private func port(_ type: AudioPort, _ id: String = "A") -> AudioPortInfo {
        AudioPortInfo(name: "Same name", rawType: "fixture", type: type, uid: id)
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
