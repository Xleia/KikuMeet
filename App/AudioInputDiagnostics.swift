import AVFoundation
import Foundation
import CryptoKit

// The deadline and iteration limit are independent. Every suspension is cancellable.
enum InputWait {
    @MainActor static func until<T: Sendable>(timeoutMS: Int, intervalMS: Int,
                                             sleep: @MainActor (Int) async throws -> Void,
                                             read: @MainActor () -> Result<T, AudioInputIssue>) async throws -> T {
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeoutMS) / 1000
        var remaining = timeoutMS / intervalMS
        while true {
            try Task.checkCancellation()
            switch read() {
            case .success(let value): return value
            case .failure(let issue):
                let left = Int(ceil((deadline - ProcessInfo.processInfo.systemUptime) * 1000))
                guard remaining > 0, left > 0 else { throw issue }
                remaining -= 1
                try await sleep(min(intervalMS, left))
            }
        }
    }
}

enum InputProfile: String, CaseIterable, Sendable {
    case measurement = "A · 录音 / 测量"
    case standard = "B · 录音 / 标准"
    case duplex = "C · 录放 / 标准"
    var category: AVAudioSession.Category { self == .duplex ? .playAndRecord : .record }
    var mode: AVAudioSession.Mode { self == .measurement ? .measurement : .default }
}

struct WiredSelection: Equatable, Sendable {
    let device: AudioPortInfo
    let profile: InputProfile
    var gain = InputGain()

    func verified(by info: AudioDiagnostics, sample: AudioSnapshot) -> Bool {
        guard let expected = device.identity, expected.kind == .external,
              info.kind == .external, info.requested == expected, info.matched, info.failure == nil,
              sample.identity == expected, sample.metrics.sampledAt != nil, sample.metrics.wired?.gain == gain,
              case .success = info.inventory.resolve(.external, required: expected) else { return false }
        if let value = gain.device {
            guard info.gainAdjustable, let actual = info.deviceGain, abs(actual - value) <= 0.01 else { return false }
        }
        return true
    }
}

extension WiredGainStore {
    init?(device: AudioPortInfo, defaults: UserDefaults) {
        self.init(device: device, defaults: defaults) { Data(SHA256.hash(data: $0)).base64EncodedString() }
    }
}

extension AudioPort {
    init(_ value: AVAudioSession.Port) {
        switch value {
        case .builtInMic: self = .builtIn
        case .usbAudio: self = .usb
        case .headsetMic: self = .headset
        case .lineIn: self = .line
        default: self = .unsupported
        }
    }
}

extension AudioPortInfo {
    init(_ port: AVAudioSessionPortDescription) {
        self.init(name: port.portName, rawType: port.portType.rawValue,
                  type: AudioPort(port.portType), uid: port.uid)
    }
}

struct AudioDiagnostics: Sendable {
    var kind: InputKind = .microphone
    var inventory = AudioInventory(ports: nil)
    var actual: [AudioPortInfo] = []
    var preferred: AudioPortInfo?
    var requested: InputIdentity?
    var category = "—"
    var mode = "—"
    var rate: Double = 0
    var channels = 0
    var active = false
    var stage = "尚未主动检测"
    var enumerationMS: Int?
    var routeMS: Int?
    var changes = 0
    var initialCount: Int?
    var failure: String?
    var gainAdjustable = false
    var deviceGain: Float?
    var matched: Bool {
        guard let requested, actual.count == 1 else { return false }
        return RouteGuard(expected: requested).permits(actual.first?.identity)
    }
}

// One owner for the shared iOS audio session, including the no-tap probe.
// Snapshot callbacks never retain AVFoundation objects or leave this process.
@MainActor final class AudioInputRun {
    private static weak var owner: AudioInputRun?
    private let session = AVAudioSession.sharedInstance()
    private var observers = [NSObjectProtocol]()
    private var began: TimeInterval?
    private var switching: TimeInterval?
    private var waitingFor: InputKind?
    private var timer: Task<Void, Never>?
    private var snapshot = AudioDiagnostics()
    private let update: @MainActor (AudioDiagnostics) -> Void
    private var closed = false
    private var originalGain: Float?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(update: @escaping @MainActor (AudioDiagnostics) -> Void) { self.update = update }

    func activate(_ profile: InputProfile, kind: InputKind, required: InputIdentity?,
                  fail: @escaping @Sendable (String) -> Void) throws {
        guard Self.owner == nil else { throw AppFailure("音频会话使用中，请先关闭其他音源测试。") }
        Self.owner = self
        snapshot.kind = kind
        snapshot.requested = required
        snapshot.stage = "配置音频会话"
        let center = NotificationCenter.default
        for name in [AVAudioSession.availableInputsChangeNotification, AVAudioSession.routeChangeNotification] {
            observers.append(center.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.closed else { return }
                    self.snapshot.changes += 1
                    self.refresh()
                    self.wakeIfReady()
                }
            })
        }
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil) { _ in
            fail("系统中断音频，请核验音源。")
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { _ in
            fail("音频服务已重置，请核验音源。")
        })
        try session.setCategory(profile.category, mode: profile.mode, options: [])
        snapshot.stage = "激活音频会话"
        try session.setActive(true)
        snapshot.active = true
        began = now
        snapshot.stage = "枚举输入"
        snapshot.initialCount = session.availableInputs?.count
        refresh()
    }

    // Wake on a useful change only. A stream of unrelated notifications must not
    // exhaust the bounded retry budget or extend its deadline.
    private func wakeIfReady() {
        if switching != nil {
            if snapshot.matched { timer?.cancel() }
        } else if let kind = waitingFor {
            let ports = snapshot.inventory.candidates(for: kind)
            if let requested = snapshot.requested {
                if ports.contains(where: { $0.identity == requested }) { timer?.cancel() }
            } else if !ports.isEmpty { timer?.cancel() }
        }
    }
    private func wait(_ ms: Int) async throws {
        try Task.checkCancellation()
        let delay = Task<Void, Never> {
            do { try await Task.sleep(for: .milliseconds(ms)) } catch { return }
        }
        timer = delay
        await withTaskCancellationHandler(operation: { await delay.value }, onCancel: { delay.cancel() })
        timer = nil
        try Task.checkCancellation()
        if closed { throw CancellationError() }
    }

    private func refresh() {
        guard !closed else { return }
        snapshot.inventory = AudioInventory(ports: session.availableInputs?.map { AudioPortInfo($0) })
        snapshot.actual = session.currentRoute.inputs.map { AudioPortInfo($0) }
        snapshot.preferred = session.preferredInput.map { AudioPortInfo($0) }
        snapshot.category = session.category.rawValue
        snapshot.mode = session.mode.rawValue
        snapshot.rate = session.sampleRate
        snapshot.channels = session.inputNumberOfChannels
        let wired = snapshot.matched && snapshot.kind == .external
        snapshot.gainAdjustable = wired && session.isInputGainSettable
        snapshot.deviceGain = wired ? session.inputGain : nil
        if let began { snapshot.enumerationMS = Int((now - began) * 1000) }
        if let switching { snapshot.routeMS = Int((now - switching) * 1000) }
        update(snapshot)
    }

    func enumerate(kind: InputKind, required: InputIdentity?, probe: Bool) async throws -> AudioPortInfo {
        waitingFor = kind
        defer { waitingFor = nil }
        let found: AudioPortInfo = try await InputWait.until(timeoutMS: 2000, intervalMS: 200, sleep: wait) {
            self.refresh()
            let list = self.snapshot.inventory
            if probe {
                if let first = list.candidates(for: kind).first { return .success(first) }
                return .failure(list.issue(for: kind) ?? .notDetected)
            }
            return list.resolve(kind, required: required)
        }
        began = nil
        if probe {
            snapshot.stage = "检测完成 · 未采集"
            update(snapshot)
        }
        return found
    }

    func select(_ device: AudioPortInfo) async throws -> RouteGuard {
        try Task.checkCancellation()
        guard let expected = device.identity, let kind = expected.kind else { throw AudioInputIssue.invalidUID }
        // Use the current AVAudioSession object, never a stale reference from the picker.
        let ports = session.availableInputs ?? []
        let list = AudioInventory(ports: ports.map { AudioPortInfo($0) })
        _ = try list.resolve(kind, required: expected).get()
        guard let selected = ports.first(where: { $0.uid == expected.uid }) else { throw AudioInputIssue.missingSelection }
        snapshot.requested = expected
        snapshot.stage = "等待实际路由"
        switching = now
        do { try session.setPreferredInput(selected) }
        catch { throw AudioInputIssue.preferenceFailed }
        let rule = RouteGuard(expected: expected)
        let _: Bool = try await InputWait.until(timeoutMS: 2000, intervalMS: 100, sleep: wait) {
            self.refresh()
            return self.snapshot.matched ? .success(true) : .failure(.routeTimeout)
        }
        switching = nil
        _ = try snapshot.inventory.resolve(kind, required: expected).get()
        snapshot.stage = "检查输入格式"
        update(snapshot)
        return rule
    }

    private var ownsWiredInput: Bool {
        guard Self.owner === self, !closed, snapshot.active,
              let expected = snapshot.requested, expected.kind == .external else { return false }
        let inputs = session.currentRoute.inputs
        guard inputs.count == 1, let actual = inputs.first,
              RouteGuard(expected: expected).permits(AudioPortInfo(actual).identity) else { return false }
        let inventory = AudioInventory(ports: session.availableInputs?.map { AudioPortInfo($0) })
        if case .success = inventory.resolve(.external, required: expected) { return true }
        return false
    }

    func setDeviceGain(_ value: Float) throws -> Float {
        guard ownsWiredInput else { throw AudioInputIssue.missingSelection }
        guard session.isInputGainSettable, (0...1).contains(value) else {
            throw AppFailure("当前输入不支持调节设备增益，请重新检测并使用默认增益。")
        }
        if originalGain == nil {
            let baseline = session.inputGain
            guard (0...1).contains(baseline) else { throw AppFailure("设备增益读数无效。") }
            originalGain = baseline
        }
        do { try session.setInputGain(value) }
        catch { throw AppFailure("系统未能调节设备增益，请重新测试。") }
        guard ownsWiredInput else { throw AudioInputIssue.missingSelection }
        refresh()
        guard let actual = snapshot.deviceGain, (0...1).contains(actual) else {
            throw AppFailure("无法确认设备增益，请重新测试。")
        }
        return actual
    }

    func restoreDeviceGain() throws {
        guard let originalGain else { throw AppFailure("无法确认初始增益，请重新测试。") }
        let actual = try setDeviceGain(originalGain)
        guard abs(actual - originalGain) <= 0.01 else { throw AppFailure("设备未恢复初始增益，请重新测试。") }
    }

    func running() {
        snapshot.stage = "采集中"
        refresh()
    }

    func finish(failure: String?) {
        guard Self.owner === self, !closed else { return }
        timer?.cancel()
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        snapshot.failure = failure
        if failure != nil { snapshot.stage += " · 失败" }
        else if snapshot.stage == "采集中" { snapshot.stage = "已停止" }
        else if began != nil || switching != nil { snapshot.stage = "已取消" }
        // Keep values from BEFORE deactivation. The inactive system route may already be the phone mic.
        refresh()
        // Never write a saved gain to a replacement route (including the phone mic).
        if let originalGain, ownsWiredInput, session.isInputGainSettable {
            do { try session.setInputGain(originalGain) }
            catch { snapshot.failure = failure ?? "无法恢复原设备增益，请重新核对。" }
        }
        closed = true
        if snapshot.active {
            do {
                try session.setActive(false, options: .notifyOthersOnDeactivation)
                snapshot.active = false
            } catch { snapshot.failure = failure ?? "系统未确认音频会话已释放。" }
        }
        Self.owner = nil
        update(snapshot)
    }
}
