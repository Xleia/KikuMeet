import AVFoundation
import Speech
import Foundation
import os
import Synchronization

struct AppFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
struct AudioSnapshot: Sendable {
    var identity: InputIdentity?
    var input = "未采集"
    var rate: Double = 0
    var channels: Int = 0
    var metrics = AudioMetrics()
    var level: Double { metrics.rmsDB }
}

/// Closing is idempotent and never waits for the main actor on the tap.
final class CaptureGate: Sendable {
    // Only the worker may drain frames accepted before a voluntary stop.
    private let state = Atomic<Int>(0)
    func isOpen() -> Bool { state.load(ordering: .acquiring) == 0 }
    func canConsume() -> Bool { state.load(ordering: .acquiring) != 2 }
    func beginDrain() -> Bool {
        state.compareExchange(expected: 0, desired: 1, ordering: .acquiringAndReleasing).exchanged
    }
    @discardableResult func close() -> Bool { state.exchange(2, ordering: .acquiringAndReleasing) != 2 }
}

/// A buffer belongs exclusively to the tap, the FIFO, or the worker. Only the
/// free list is shared. Never return an AnalyzerInput's backing storage here.
final class AudioBufferPool: @unchecked Sendable {
    private let lock = NSLock()
    private let format: AVAudioFormat
    private let capacity: AVAudioFrameCount
    private var available: [AVAudioPCMBuffer] = []

    init(format: AVAudioFormat, capacity: AVAudioFrameCount, count: Int) throws {
        self.format = format
        self.capacity = capacity
        available.reserveCapacity(count)
        for _ in 0..<count {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
                throw AppFailure("音频缓冲区分配失败")
            }
            available.append(buffer)
        }
    }

    func copy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard source.format == format, source.frameLength > 0 else { return nil }
        // The system may deliver more frames than requested. Never truncate.
        if source.frameLength > capacity { return Self.detachedCopy(source) }
        lock.lock()
        let destination = available.popLast()
        lock.unlock()
        guard let destination else { return nil }
        guard Self.copySamples(source, to: destination) else { recycle(destination); return nil }
        return destination
    }

    func recycle(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameCapacity == capacity else { return }
        lock.lock()
        available.append(buffer)
        lock.unlock()
    }

    static func detachedCopy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let destination = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength),
              copySamples(source, to: destination) else { return nil }
        return destination
    }

    private static func copySamples(_ source: AVAudioPCMBuffer, to destination: AVAudioPCMBuffer) -> Bool {
        destination.frameLength = source.frameLength
        let src = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let dst = UnsafeMutableAudioBufferListPointer(destination.mutableAudioBufferList)
        guard src.count == dst.count else { return false }
        for i in src.indices {
            guard let a = src[i].mData, let b = dst[i].mData,
                  src[i].mDataByteSize <= dst[i].mDataByteSize else { return false }
            memcpy(b, a, Int(src[i].mDataByteSize))
        }
        return true
    }
}

private struct OwnedBuffer: @unchecked Sendable { let value: AVAudioPCMBuffer }
private struct ConversionTarget: @unchecked Sendable { let value: AVAudioFormat? }

@MainActor final class AudioCapture {
    private var engine: AVAudioEngine?
    private var activeSession = false
    private var tapInstalled = false
    private var gate: CaptureGate?
    private var frames: AsyncStream<OwnedBuffer>.Continuation?
    private var worker: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    nonisolated private static func identity(_ port: AVAudioSessionPortDescription) -> InputIdentity? {
        guard !port.uid.isEmpty else { return nil }
        switch port.portType {
        case .builtInMic: return .init(uid: port.uid, kind: .microphone)
        case .usbAudio: return .init(uid: port.uid, kind: .external)
        default: return nil
        }
    }
    nonisolated private static func matches(_ rule: RouteGuard) -> Bool {
        let ports = AVAudioSession.sharedInstance().currentRoute.inputs
        guard ports.count == 1, let port = ports.first else { return false }
        return rule.permits(identity(port))
    }
    func start(kind: InputKind, required: InputIdentity?, target: AVAudioFormat?,
               input: AsyncStream<AnalyzerInput>.Continuation?,
               onMetrics: @escaping @MainActor @Sendable (AudioMetrics) -> Void,
               onFailure: @escaping @MainActor @Sendable (String) -> Void) throws -> AudioSnapshot {
        stop()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true); activeSession = true
            let choices = (session.availableInputs ?? []).filter { Self.identity($0)?.kind == kind }
            guard choices.count == 1, let port = choices.first, let expected = Self.identity(port) else {
                throw AppFailure(kind == .external ? "未找到唯一 USB 音频输入。检查采集设备是否真的支持输入。" : "未找到唯一内置麦克风。请断开其他音源后重试。")
            }
            guard required == nil || required == expected else {
                throw AppFailure("音源与本场不一致。请接回原设备，或结束后另开会议。")
            }
            try session.setPreferredInput(port)
            let rule = RouteGuard(expected: expected)
            guard Self.matches(rule) else { throw AppFailure("实际输入与所选音源不一致。未开始采集，请重新连接后重试。") }
            let newEngine = AVAudioEngine(); engine = newEngine
            let node = newEngine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw AppFailure("输入格式无效，重新连接音源。") }
            if let target, format != target, AVAudioConverter(from: format, to: target) == nil {
                throw AppFailure("无法转换当前音源格式，请更换输入设备。")
            }
            let localGate = CaptureGate(); gate = localGate
            let depth = 24
            // One extra buffer for the worker and one for the tap.
            let pool = try AudioBufferPool(format: format, capacity: 4096, count: depth + 2)
            let (stream, continuation) = AsyncStream<OwnedBuffer>.makeStream(bufferingPolicy: .bufferingOldest(depth))
            frames = continuation
            let fail: @Sendable (String) -> Void = Self.failureHandler(gate: localGate, handler: onFailure)
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil, using: Self.routeObserver(rule: rule, fail: fail)))
            observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil, using: Self.notificationHandler("系统中断音频，请核验音源。", fail: fail)))
            observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil, using: Self.notificationHandler("音频服务已重置，请核验音源。", fail: fail)))
            observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: newEngine, queue: nil, using: Self.notificationHandler("音频配置改变，已停止。请重新核验输入。", fail: fail)))
            node.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(rule: rule, gate: localGate, pool: pool, continuation: continuation, fail: fail))
            tapInstalled = true
            newEngine.prepare(); try newEngine.start()
            guard localGate.isOpen(), Self.matches(rule) else { throw AppFailure("启动时输入发生变化，已停止。") }
            // Only the visual meter can skip stale values. Never wait for SwiftUI
            // on the path that feeds the speech analyzer.
            let (levels, meter) = AsyncStream<AudioMetrics>.makeStream(bufferingPolicy: .bufferingNewest(1))
            meterTask = Task { @MainActor in
                for await value in levels {
                    guard !Task.isCancelled, localGate.isOpen() else { break }
                    onMetrics(value)
                }
            }
            worker = Self.consume(stream, pool: pool, target: ConversionTarget(value: target), input: input, rule: rule, gate: localGate, meter: meter, fail: fail)
            return AudioSnapshot(identity: expected, input: "\(port.portName) [\(port.portType.rawValue)]", rate: format.sampleRate, channels: Int(format.channelCount))
        } catch { stop(); throw error }
    }
    var isAccepting: Bool { gate?.isOpen() == true }
    @discardableResult
    func stop(drain: Bool = false) -> Task<Void, Never>? {
        let draining = drain && gate?.beginDrain() == true
        if !draining { gate?.close() }
        gate = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }; observers.removeAll()
        if tapInstalled { engine?.inputNode.removeTap(onBus: 0); tapInstalled = false }
        engine?.stop(); engine = nil
        frames?.finish(); frames = nil
        let remaining = worker
        if !draining { remaining?.cancel() }
        worker = nil
        meterTask?.cancel(); meterTask = nil
        if activeSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            activeSession = false
        }
        return draining ? remaining : nil
    }
    nonisolated private static func failureHandler(gate: CaptureGate, handler: @escaping @MainActor @Sendable (String) -> Void) -> @Sendable (String) -> Void {
        { message in if gate.close() { Task { @MainActor in handler(message) } } }
    }
    nonisolated private static func notificationHandler(_ text: String, fail: @escaping @Sendable (String) -> Void) -> @Sendable (Notification) -> Void {
        { _ in fail(text) }
    }
    nonisolated private static func routeObserver(rule: RouteGuard, fail: @escaping @Sendable (String) -> Void) -> @Sendable (Notification) -> Void {
        { notification in
            let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
            if !matches(rule) || reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                fail("输入断开或切换，请接回原音源。不会自动切换麦克风。")
            }
        }
    }
    nonisolated private static func tap(rule: RouteGuard, gate: CaptureGate, pool: AudioBufferPool, continuation: AsyncStream<OwnedBuffer>.Continuation, fail: @escaping @Sendable (String) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard gate.isOpen() else { return }
            guard matches(rule) else { fail("实际输入已变化，采集停止。"); return }
            guard buffer.frameLength > 0 else { return }
            guard let copy = pool.copy(buffer) else {
                fail("音频格式变化或缓冲区不可用，已停止。")
                return
            }
            guard gate.isOpen() else { pool.recycle(copy); return }
            switch continuation.yield(OwnedBuffer(value: copy)) {
            case .enqueued: break
            case .dropped:
                pool.recycle(copy) // bufferingOldest rejects the incoming buffer
                fail("音频处理积压，已停止以避免缺失字幕。")
            case .terminated:
                pool.recycle(copy)
                fail("音频输入流已关闭，已停止。")
            @unknown default: fail("音频输入流状态异常，已停止。")
            }
        }
    }
    nonisolated private static func consume(_ stream: AsyncStream<OwnedBuffer>, pool: AudioBufferPool, target: ConversionTarget, input: AsyncStream<AnalyzerInput>.Continuation?, rule: RouteGuard, gate: CaptureGate, meter: AsyncStream<AudioMetrics>.Continuation, fail: @escaping @Sendable (String) -> Void) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) {
            defer { meter.finish() }
            var converter: AVAudioConverter?
            var lastMeter: TimeInterval = -1
            var metrics = AudioMetrics()
            for await frame in stream {
                guard !Task.isCancelled, gate.canConsume() else { break }
                guard !gate.isOpen() || matches(rule) else { fail("音源发生变化，已停止。"); break }
                let buffer = frame.value
                defer { pool.recycle(buffer) }
                metrics.recordInput(frames: Int(buffer.frameLength), rate: buffer.format.sampleRate)
                let now = ProcessInfo.processInfo.systemUptime
                // Sample the level after the buffer is processed, not on the audio tap.
                defer {
                    if gate.isOpen(), now - lastMeter >= 0.1 {
                        lastMeter = now
                        let measurement = levels(buffer)
                        metrics.sample(rms: measurement.rms, peak: measurement.peak, uptime: now)
                        meter.yield(metrics)
                    }
                }
                guard let target = target.value, let input else { continue }
                do {
                    let output: AVAudioPCMBuffer
                    if buffer.format == target {
                        // The analyzer may retain this block after yield returns.
                        guard let detached = AudioBufferPool.detachedCopy(buffer) else {
                            throw AppFailure("无法复制识别输入")
                        }
                        output = detached
                    } else {
                        if converter == nil { converter = AVAudioConverter(from: buffer.format, to: target) }
                        guard let converter, converter.inputFormat == buffer.format else { throw AppFailure("采样率或声道改变") }
                        output = try convert(buffer, using: converter)
                    }
                    guard !Task.isCancelled, gate.canConsume(), !gate.isOpen() || matches(rule) else { fail("音源已改变，停止处理"); break }
                    if output.frameLength > 0 {
                        switch input.yield(AnalyzerInput(buffer: output)) {
                        case .enqueued: metrics.recordSubmitted(frames: Int(output.frameLength), rate: output.format.sampleRate)
                        case .dropped: fail("识别输入队列积压，已停止。")
                        case .terminated: fail("识别输入流已关闭，已停止。")
                        @unknown default: fail("识别输入流状态异常，已停止。")
                        }
                    }
                } catch { fail("音频转换失败：\(error.localizedDescription)"); break }
            }
        }
    }
    nonisolated static func convert(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter) throws -> AVAudioPCMBuffer {
        let format = converter.outputFormat
        let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 256)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw AppFailure("无法分配转换缓冲区") }
        // The converter can ask for input repeatedly. Hand off our copy exactly
        // once, then signal a temporary gap without ending the ongoing stream.
        let pending = OSAllocatedUnfairLock<OwnedBuffer?>(initialState: OwnedBuffer(value: buffer))
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, flag in
            let next = pending.withLock { frame in
                defer { frame = nil }
                return frame
            }
            guard let next else { flag.pointee = .noDataNow; return nil }
            flag.pointee = .haveData
            return next.value
        }
        if status == .error { throw error ?? NSError(domain: "Asakai.Audio", code: 1) }
        return output
    }
    nonisolated static func level(_ buffer: AVAudioPCMBuffer) -> Double { levels(buffer).rms }
    nonisolated static func levels(_ buffer: AVAudioPCMBuffer) -> (rms: Double, peak: Double) {
        guard buffer.frameLength > 0 else { return (-80, -80) }
        let n = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard channels > 0 else { return (-80, -80) }
        let interleaved = buffer.format.isInterleaved
        var sum = 0.0, peak = 0.0
        // The tap normally provides float32. Account for both interleaved and planar PCM.
        for c in 0..<channels {
            let plane = interleaved ? 0 : c
            for i in 0..<n {
                let index = interleaved ? i*channels+c : i
                let x: Double
                if let data = buffer.floatChannelData { x = Double(data[plane][index]) }
                else if let data = buffer.int16ChannelData { x = Double(data[plane][index])/32768 }
                else if let data = buffer.int32ChannelData { x = Double(data[plane][index])/2147483648 }
                else { return (-80, -80) }
                guard x.isFinite else { continue }
                sum += x*x; peak = max(peak, abs(x))
            }
        }
        let rmsDB = max(-80, min(0, 20 * log10(max(sqrt(sum / Double(n*channels)), 0.0001))))
        let peakDB = max(-80, min(0, 20 * log10(max(peak, 0.0001))))
        return (rmsDB, peakDB)
    }
}
