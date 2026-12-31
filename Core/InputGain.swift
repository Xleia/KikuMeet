import Foundation

/// Carried by a single confirmed wired selection. nil leaves the system gain alone.
struct InputGain: Sendable, Equatable {
    let device: Float?
    let reductionDB: Int
    var scale: Double { pow(10, -Double(reductionDB) / 20) }

    init(device: Float? = nil, reductionDB: Int = 0) {
        self.device = device.flatMap { (0...1).contains($0) ? $0 : nil }
        self.reductionDB = min(40, max(0, reductionDB))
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
