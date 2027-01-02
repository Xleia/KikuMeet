#if !SWIFT_PACKAGE
import AVFoundation
import Speech
import Translation
import XCTest
@testable import Asakai

// Uses synthetic PCM and injected resource results only. No microphone or downloads.
final class DevicePipelineTests: XCTestCase {
    func testPortMappingUsesAVFoundationConstants() {
        XCTAssertEqual(AudioPort(.builtInMic), .builtIn)
        XCTAssertEqual(AudioPort(.usbAudio), .usb)
        XCTAssertEqual(AudioPort(.headsetMic), .headset)
        XCTAssertEqual(AudioPort(.lineIn), .line)
        XCTAssertEqual(AudioPort(.bluetoothHFP), .unsupported)
        XCTAssertEqual(AudioPort(.headphones), .unsupported)
        XCTAssertEqual(InputProfile.measurement.category, .record)
        XCTAssertEqual(InputProfile.measurement.mode, .measurement)
        XCTAssertEqual(InputProfile.standard.category, .record)
        XCTAssertEqual(InputProfile.standard.mode, .default)
        XCTAssertEqual(InputProfile.duplex.category, .playAndRecord)
        XCTAssertEqual(InputProfile.duplex.mode, .default)
    }

    func testPreferredDoesNotAuthorizeAnAmbiguousOrDifferentActualRoute() {
        let target = AudioPortInfo(name: "test", rawType: "line", type: .line, uid: "one")
        let mic = AudioPortInfo(name: "test", rawType: "mic", type: .builtIn, uid: "two")
        var snapshot = AudioDiagnostics()
        snapshot.preferred = target
        snapshot.requested = target.identity
        let rejected: [[AudioPortInfo]] = [[], [mic], [target, mic], [target, target]]
        for actual in rejected {
            snapshot.actual = actual
            XCTAssertFalse(snapshot.matched)
        }
        snapshot.actual = [target]
        XCTAssertTrue(snapshot.matched)
    }

    @MainActor func testWiredHandoffDoesNotAuthorizeOrReplaceAPausedMeeting() async {
        let meter = MeetingModel(), live = MeetingModel()
        let input = AudioPortInfo(name: "test", rawType: "line", type: .line, uid: "one")
        let choice = WiredSelection(device: input, profile: .duplex, gain: InputGain(device: 0.5, reductionDB: 12))
        meter.switchMode(.meter)
        meter.selectInput(.external)
        XCTAssertFalse(meter.inputConfirmed)
        XCTAssertTrue(meter.chooseWired(choice))
        meter.authorized = true
        XCTAssertTrue(live.chooseWired(choice))
        XCTAssertEqual(live.wiredSelection, meter.wiredSelection)
        XCTAssertFalse(live.authorized)
        meter.selectProfile(.standard)
        XCTAssertEqual(meter.inputGain, InputGain())
        XCTAssertFalse(meter.authorized)
        XCTAssertFalse(meter.inputConfirmed)
        XCTAssertEqual(live.inputProfile, .duplex)
        live.authorized = true
        await live.start(using: { _ in AudioSnapshot(identity: input.identity) })?.value
        live.interrupt(reason: "断开")
        let other = AudioPortInfo(name: "test", rawType: "USB", type: .usb, uid: "two")
        XCTAssertFalse(live.chooseWired(WiredSelection(device: other, profile: .measurement)))
        XCTAssertEqual(live.wiredSelection, choice)
        XCTAssertEqual(live.phase, .paused)
        live.adjustWiredGain(InputGain())
        XCTAssertEqual(live.inputGain, choice.gain)
        live.stop()
        live.selectInput(.microphone)
        XCTAssertNil(live.wiredSelection)
        XCTAssertEqual(live.inputProfile, .measurement)
        XCTAssertEqual(live.inputGain, InputGain())
    }

    @MainActor func testPickerMemoryAndResetNeverAuthorizeOrCommitUntestedChanges() async throws {
        let suite = "picker-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let port = AudioPortInfo(name: "fixture", rawType: "usb", type: .usb, uid: "fixture-uid")
        let saved = InputGain(device: 0.3, reductionDB: 8)
        let store = try XCTUnwrap(WiredGainStore(device: port, defaults: defaults))
        store.save(saved, remember: true)
        let meter = MeetingModel(defaults: defaults)
        meter.switchMode(.meter)
        meter.selectWiredDevice(port)
        XCTAssertEqual(meter.savedWiredGain, saved)
        XCTAssertEqual(meter.inputGain, saved)
        XCTAssertFalse(meter.authorized)
        meter.resetWiredGain()
        XCTAssertEqual(meter.inputGain, InputGain())
        XCTAssertNil(meter.verifiedWiredSelection)
        XCTAssertFalse(meter.confirmWiredSelection { _ in XCTFail("No test sample"); return true })
        XCTAssertEqual(store.load().gain, saved)
        let home = MeetingModel(defaults: defaults)
        home.selectWiredDevice(port)
        XCTAssertEqual(home.inputGain, saved)
        XCTAssertTrue(home.chooseWired(try XCTUnwrap(meter.wiredSelection)))
        XCTAssertEqual(home.inputGain, InputGain())
        XCTAssertFalse(home.authorized)
        store.save(saved, remember: false)
        meter.selectWiredDevice(port)
        XCTAssertFalse(meter.rememberWiredGain)
        XCTAssertEqual(meter.inputGain, InputGain())
        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.contains(port.uid) })
    }

    func testHandoffRequiresFreshGainSampleAndUniqueMatchingRoute() {
        let port = AudioPortInfo(name: "fixture", rawType: "usb", type: .usb, uid: "input")
        let gain = InputGain(device: 0.3, reductionDB: 8)
        let choice = WiredSelection(device: port, profile: .measurement, gain: gain)
        var info = AudioDiagnostics()
        info.kind = .external
        info.actual = [port]
        info.requested = port.identity
        info.inventory = AudioInventory(ports: [port])
        info.gainAdjustable = true
        info.deviceGain = gain.device
        var sample = AudioSnapshot(identity: port.identity)
        XCTAssertFalse(choice.verified(by: info, sample: sample))
        sample.metrics.sample(rms: -25, peak: -6, uptime: 1)
        sample.metrics.wired = WiredLevels(gain: gain, processedRMS: -33, processedPeak: -14,
                                           recentPeak: -6, fullScaleRisk: false)
        XCTAssertTrue(choice.verified(by: info, sample: sample))
        XCTAssertFalse(WiredSelection(device: port, profile: .measurement).verified(by: info, sample: sample))
        info.deviceGain = 0.7
        XCTAssertFalse(choice.verified(by: info, sample: sample))
        info.deviceGain = gain.device
        info.inventory = AudioInventory(ports: [port, port])
        XCTAssertFalse(choice.verified(by: info, sample: sample))
        info.inventory = AudioInventory(ports: [port])
        info.actual = []
        XCTAssertFalse(choice.verified(by: info, sample: sample))
    }

    @MainActor func testProbeCancelledBeforeOpeningCannotAuthorizeOrResume() async {
        let meter = MeetingModel()
        meter.switchMode(.meter)
        meter.selectInput(.external)
        meter.probeInputs()
        XCTAssertEqual(meter.phase, .preparing)
        // No suspension before cancellation. Never activates hardware.
        meter.background()
        meter.foreground()
        await Task.yield()
        XCTAssertFalse(meter.busy)
        XCTAssertFalse(meter.diagnostics.active)
        XCTAssertNil(meter.audio.identity)
        XCTAssertFalse(meter.authorized)
        XCTAssertFalse(meter.inputConfirmed)
    }

    func testGracefulDrainNeverReopensTapOrRevivesAbortedInput() {
        let gate = CaptureGate()
        XCTAssertTrue(gate.beginDrain())
        XCTAssertFalse(gate.isOpen())
        XCTAssertTrue(gate.canConsume())
        XCTAssertTrue(gate.close())
        XCTAssertFalse(gate.beginDrain())
        XCTAssertFalse(gate.canConsume())
        let interrupted = CaptureGate()
        interrupted.close()
        XCTAssertFalse(interrupted.beginDrain())
        XCTAssertFalse(interrupted.canConsume())
    }
    func testFastCaptionsAreDefaultAndBothModesStreamPreviews() async {
        let fast = await MainActor.run { MeetingModel().fastCaptions }
        XCTAssertTrue(fast)
        XCTAssertEqual(SpeechResources.reportingOptions(fast: fast), [.volatileResults, .fastResults])
        XCTAssertEqual(SpeechResources.reportingOptions(fast: false), [.volatileResults])
        for speed in [false, true] {
            XCTAssertEqual(SpeechResources.reportingOptions(fast: speed, terminology: true),
                           [.volatileResults])
        }
    }

    func testLocalTranslationRecoversOnceAndNeverRetriesInvalidText() async throws {
        var calls = 0
        let value = try await AppleTranslation.withLocalRetry {
            calls += 1
            if calls == 1 { throw TranslationError.notInstalled }
            return "尚未结束。"
        }
        XCTAssertEqual(value, "尚未结束。")
        XCTAssertEqual(calls, 2)
        calls = 0
        do {
            _ = try await AppleTranslation.withLocalRetry {
                calls += 1
                throw TranslationError.nothingToTranslate
            }
            XCTFail("Invalid text should not succeed")
        } catch TranslationError.nothingToTranslate {}
        XCTAssertEqual(calls, 1)
    }

    func testMissingResourcesAndCancellationStayLocal() async throws {
        var calls = 0
        do {
            _ = try await AppleTranslation.withLocalRetry {
                calls += 1
                throw TranslationError.notInstalled
            }
            XCTFail("Missing resources should not succeed")
        } catch is MissingTranslationResources {}
        XCTAssertEqual(calls, 2)
        let work = Task {
            try await AppleTranslation.withLocalRetry {
                withUnsafeCurrentTask { $0?.cancel() }
                throw TranslationError.internalError
            }
        }
        do { _ = try await work.value; XCTFail("Cancelled work must stop") }
        catch is CancellationError {}
    }

    func testDigitalGainMutatesOnlyOwnedCopyAndRetainsRawClippingAcrossBuffers() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let original = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2))
        original.frameLength = 2
        let data = try XCTUnwrap(original.floatChannelData)
        for i in 0..<2 { data[0][i] = 0.5; data[1][i] = -1 }
        var detector = FullScaleDetector()
        for pass in 0..<2 {
            let copy = try XCTUnwrap(AudioBufferPool.detachedCopy(original))
            let gain = InputGain(reductionDB: 20)
            let result = try XCTUnwrap(AudioCapture.processWired(copy, gain: gain, detector: &detector))
            XCTAssertEqual(result.risk, pass == 1)
            XCTAssertEqual(result.peak, 0, accuracy: 0.001)
            XCTAssertEqual(result.processedPeak, -20, accuracy: 0.001)
            XCTAssertEqual(result.processedRMS, result.rms - 20, accuracy: 0.001)
            XCTAssertEqual(AudioCapture.level(copy), result.processedRMS, accuracy: 0.001)
            let output = try XCTUnwrap(copy.floatChannelData)
            XCTAssertEqual(output[0][1], 0.05, accuracy: 0.00001)
            XCTAssertEqual(output[1][0], -0.1, accuracy: 0.00001)
            XCTAssertEqual(data[1][0], -1)
        }
    }

    func testInterleavedIntegerGainPreservesChannelOrderAndDefaultSamples() throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 2, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3))
        buffer.frameLength = 3
        let data = try XCTUnwrap(buffer.int16ChannelData)[0]
        for i in 0..<3 { data[2*i] = Int16.min; data[2*i+1] = 1000 }
        var detector = FullScaleDetector()
        let untouched = try XCTUnwrap(AudioCapture.processWired(buffer, gain: InputGain(), detector: &detector))
        XCTAssertEqual(untouched.processedRMS, untouched.rms)
        XCTAssertEqual(data[0], Int16.min)
        let result = try XCTUnwrap(AudioCapture.processWired(buffer, gain: InputGain(reductionDB: 20), detector: &detector))
        XCTAssertTrue(result.risk)
        for i in 0..<3 { XCTAssertEqual(data[2*i], -3277); XCTAssertEqual(data[2*i+1], 100) }
    }

    func testPeakMeterDetectsNearFullScaleInEitherChannel() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 100))
        buffer.frameLength = 100
        let data = try XCTUnwrap(buffer.floatChannelData)
        for channel in 0..<2 {
            for i in 0..<100 { data[channel][i] = 0 }
        }
        data[1][10] = -1
        let measured = AudioCapture.levels(buffer)
        XCTAssertEqual(measured.peak, 0, accuracy: 0.001)
        XCTAssertEqual(measured.rms, 20 * log10(1.0 / sqrt(200.0)), accuracy: 0.001)
        XCTAssertEqual(AudioCapture.level(buffer), measured.rms, accuracy: 0.001)
    }

    func testStereoMeterUsesBothChannelsAndSilenceFloor() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 100))
        buffer.frameLength = 100
        let channels = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<100 {
            channels[0][frame] = 0
            channels[1][frame] = 0
        }
        XCTAssertEqual(AudioCapture.level(buffer), -80)
        for frame in 0..<100 { channels[1][frame] = 0.5 }
        XCTAssertEqual(AudioCapture.level(buffer), -9.031, accuracy: 0.01)
    }

    func testContinuousDownsamplingConsumesEachBlockOnce() throws {
        let source = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let target = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let converter = try XCTUnwrap(AVAudioConverter(from: source, to: target))
        var frames = 0
        for _ in 0..<3 {
            let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 4800))
            input.frameLength = 4800
            let samples = try XCTUnwrap(input.floatChannelData)[0]
            for frame in 0..<4800 { samples[frame] = 0.5 }
            let output = try AudioCapture.convert(input, using: converter)
            XCTAssertEqual(output.format.sampleRate, 16_000)
            XCTAssertGreaterThan(AudioCapture.level(output), -10)
            frames += Int(output.frameLength)
        }
        // 300 ms at 16 kHz, allowing for the resampler's initial filter delay.
        XCTAssertTrue((4500...4800).contains(frames), "Unexpected frame count: \(frames)")
    }

    func testDismissedPreparationCannotOverwriteRetry() async {
        let model = await MeetingModel()
        await model.prepareTranslationResources {
            await model.cancelTranslationPreparation()
            await model.prepareTranslationResources { .installed }
            return .unsupported
        }
        await MainActor.run {
            XCTAssertFalse(model.busy)
            XCTAssertEqual(model.translationStatus, .installed)
            XCTAssertNil(model.translationResourceError)
        }
    }

    func testPreparationFailureAllowsRetry() async {
        let model = await MeetingModel()
        await model.prepareTranslationResources { throw AppFailure("测试错误") }
        await MainActor.run {
            XCTAssertFalse(model.busy)
            XCTAssertNotNil(model.translationResourceError)
        }
        await model.prepareTranslationResources { .installed }
        await MainActor.run {
            XCTAssertFalse(model.busy)
            XCTAssertNil(model.translationResourceError)
            XCTAssertEqual(model.translationStatus, .installed)
        }
    }

    @MainActor func testBackgroundCancelsSpeechPreparationAndIgnoresLateResult() async {
        let model = MeetingModel()
        let first = model.refreshResources(downloadSpeech: true, checkSpeech: {
            XCTAssertTrue(model.checkingResources)
            model.background()
            XCTAssertFalse(model.busy)
            if case .preparing = model.speechStatus { XCTFail("Cancelled check still appears active") }
            let next = model.refreshResources(checkSpeech: { .installed }, checkTranslation: { .installed })
            await next?.value
            return .unavailable("obsolete")
        }, checkTranslation: {
            XCTFail("Obsolete speech check continued to the next stage")
            return .unsupported
        })
        XCTAssertNotNil(first)
        await first?.value
        XCTAssertTrue(model.languageReady)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.authorized)
        XCTAssertEqual(model.phase, .idle)
    }

    func testSuccessfulResourceRefreshClearsOldPreparationError() async {
        let model = await MeetingModel()
        await model.prepareTranslationResources { throw AppFailure("unavailable") }
        await MainActor.run { XCTAssertNotNil(model.translationResourceError) }
        let task = await MainActor.run {
            model.refreshResources(checkSpeech: { .installed }, checkTranslation: { .installed })
        }
        await task?.value
        await MainActor.run {
            XCTAssertNil(model.translationResourceError)
            XCTAssertTrue(model.languageReady)
            XCTAssertFalse(model.busy)
        }
    }

    @MainActor func testCancelledStartKeepsPreviousMeetingIdentity() async {
        let model = MeetingModel()
        let originalID = model.meetingID
        model.authorized = true
        model.start()
        // No suspension before stop: the permission request must never run.
        model.stop()
        XCTAssertEqual(model.meetingID, originalID)
        XCTAssertNil(model.transcript.session)
        XCTAssertFalse(model.authorized)
        XCTAssertFalse(model.busy)
    }

    @MainActor func testFailedStartKeepsHistoryUntilSuccessfulCapture() async throws {
        var previous = Transcript()
        let id = previous.begin()
        let token = try XCTUnwrap(previous.accept(.init(session: id, span: .init(start: 0, end: 10),
                                                       text: "前回", final: true)))
        XCTAssertTrue(previous.complete(token, .translated("上一场")))
        previous.stop()
        let model = MeetingModel(transcript: previous)
        let oldID = model.meetingID
        model.authorized = true
        let failed = model.start { _ in throw AppFailure("USB unavailable") }
        await failed?.value
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.meetingID, oldID)
        XCTAssertEqual(model.transcript.segments, previous.segments)
        XCTAssertFalse(model.authorized)
        model.authorized = true
        let opened = model.start { _ in AudioSnapshot() }
        await opened?.value
        XCTAssertEqual(model.phase, .running)
        XCTAssertNotEqual(model.meetingID, oldID)
        XCTAssertTrue(model.transcript.segments.isEmpty)
        XCTAssertNotNil(model.transcript.session)
        model.stop()
    }

    func testUnavailableTranslationDoesNotEnablePreview() async {
        let model = await MeetingModel()
        await model.prepareTranslationResources { .unsupported }
        await MainActor.run {
            XCTAssertFalse(model.translationStatus.isReady)
            XCTAssertFalse(model.languageReady)
            XCTAssertNotNil(model.translationResourceError)
        }
        await model.prepareTranslationResources { .installed }
        await MainActor.run {
            XCTAssertTrue(model.translationStatus.isReady)
            XCTAssertFalse(model.languageReady) // Speech is still unchecked.
            XCTAssertFalse(model.modelStatus.isReady)
            XCTAssertFalse(model.canStart)
        }
    }

    func testCaptureGateCannotReopenAfterInterruption() {
        let gate = CaptureGate()
        XCTAssertTrue(gate.isOpen())
        XCTAssertTrue(gate.close())
        XCTAssertFalse(gate.isOpen())
        XCTAssertFalse(gate.close())
        XCTAssertFalse(gate.isOpen())
    }

    func testCapturePoolSeparatesLiveFramesAndReusesReleasedStorage() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let pool = try AudioBufferPool(format: format, capacity: 128, count: 2)
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 128))
        input.frameLength = 128
        let channels = try XCTUnwrap(input.floatChannelData)
        for i in 0..<128 { channels[0][i] = 0.25; channels[1][i] = -0.75 }
        let first = try XCTUnwrap(pool.copy(input))
        channels[1][0] = 0
        let second = try XCTUnwrap(pool.copy(input))
        XCTAssertFalse(first === second)
        XCTAssertEqual(first.floatChannelData?[1][0], -0.75)
        XCTAssertEqual(second.floatChannelData?[1][0], 0)
        XCTAssertNil(pool.copy(input))
        let submitted = try XCTUnwrap(AudioBufferPool.detachedCopy(first))
        pool.recycle(first)
        input.frameLength = 32
        let reused = try XCTUnwrap(pool.copy(input))
        XCTAssertTrue(reused === first)
        XCTAssertEqual(submitted.frameLength, 128)
        XCTAssertEqual(submitted.floatChannelData?[1][0], -0.75)
        XCTAssertEqual(reused.frameLength, 32)
        XCTAssertEqual(reused.floatChannelData?[1][0], 0)
    }

    func testCapturePoolRejectsFormatChangeAndHandlesLargeFrames() throws {
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let other = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let pool = try AudioBufferPool(format: mono, capacity: 128, count: 1)
        let wrong = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: other, frameCapacity: 128))
        wrong.frameLength = 128
        XCTAssertNil(pool.copy(wrong))
        let large = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 256))
        large.frameLength = 256
        for i in 0..<256 { large.floatChannelData?[0][i] = 0.5 }
        let copy = try XCTUnwrap(pool.copy(large))
        XCTAssertEqual(copy.frameLength, 256)
        XCTAssertEqual(AudioCapture.level(copy), -6.02, accuracy: 0.01)
        pool.recycle(copy)
        large.frameLength = 64
        XCTAssertNotNil(pool.copy(large))
    }
}
#endif
