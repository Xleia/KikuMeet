import Foundation

/// nil uses the input's original gain, never an assumed percentage.
struct InputGain: Sendable, Equatable {
    let device: Float?
    let reductionDB: Int
    var scale: Double { pow(10, -Double(reductionDB) / 20) }

    init(device: Float? = nil, reductionDB: Int = 0) {
        self.device = device.flatMap { (0...1).contains($0) ? $0 : nil }
        self.reductionDB = min(40, max(0, reductionDB))
    }
}

/// Only the gain settings are reusable. A preset cannot select a route or grant capture.
struct WiredGainStore {
    private struct Record: Codable {
        let remember: Bool
        let device: Float?
        let reductionDB: Int
    }
    private let defaults: UserDefaults
    private let key: String

    init?(device: AudioPortInfo, defaults: UserDefaults, digest: (Data) -> String) {
        guard let identity = device.identity, identity.kind == .external else { return nil }
        let tag: String
        switch identity.port {
        case .usb: tag = "usb"
        case .headset: tag = "headset"
        case .line: tag = "line"
        default: return nil
        }
        self.defaults = defaults
        key = "wired.gain.v1." + digest(Data("\(tag):\(identity.uid)".utf8))
    }

    func load() -> (remember: Bool, gain: InputGain?) {
        guard let data = defaults.data(forKey: key),
              let record = try? JSONDecoder().decode(Record.self, from: data) else { return (true, nil) }
        guard record.remember else { return (false, nil) }
        let gain = InputGain(device: record.device, reductionDB: record.reductionDB)
        guard gain.device == record.device, gain.reductionDB == record.reductionDB else { return (true, nil) }
        return (true, gain)
    }

    func save(_ gain: InputGain, remember: Bool) {
        if remember && gain == InputGain() {
            defaults.removeObject(forKey: key)
            return
        }
        // Opt-out replaces any previous values; keep just the disabled preference.
        let value = remember ? gain : InputGain()
        let record = Record(remember: remember, device: value.device, reductionDB: value.reductionDB)
        defaults.set(try? JSONEncoder().encode(record), forKey: key)
    }
}

/// Worker-local, never sent to the UI. Track the two rails separately on each channel.
struct FullScaleDetector {
    private var runs: [Int] = []
    mutating func prepare(channels: Int) {
        if runs.count != channels { runs = Array(repeating: 0, count: channels) }
    }
    mutating func observe(_ sample: Double, channel: Int) -> Bool {
        // Includes the positive Int16 rail (32767 / 32768).
        let old = runs[channel]
        if sample >= 0.99996 { runs[channel] = min(3, max(0, old) + 1) }
        else if sample <= -0.99996 { runs[channel] = max(-3, min(0, old) - 1) }
        else { runs[channel] = 0 }
        return abs(runs[channel]) == 3
    }
}

/// A monotone queue of block maxima. No PCM, identifiers or session history.
struct PeakWindow {
    private var maxima: [(time: TimeInterval, peak: Double)] = []
    private var lastRisk: TimeInterval?
    private(set) var peakDB = -80.0
    private(set) var atRisk = false

    mutating func record(peak: Double, risk: Bool, now: TimeInterval) {
        while let first = maxima.first, now - first.time >= 10 { maxima.removeFirst() }
        while let last = maxima.last, last.peak <= peak { maxima.removeLast() }
        maxima.append((now, peak))
        peakDB = maxima.first?.peak ?? peak
        if risk { lastRisk = now }
        atRisk = lastRisk.map { now - $0 < 10 } ?? false
    }
}

struct WiredLevels: Sendable {
    let gain: InputGain
    let processedRMS: Double
    let processedPeak: Double
    let recentPeak: Double
    let fullScaleRisk: Bool
}
