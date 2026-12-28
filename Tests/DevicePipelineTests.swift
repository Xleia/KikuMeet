#if !SWIFT_PACKAGE
import AVFoundation
import Speech
import Translation
import XCTest
@testable import Asakai

// Uses synthetic PCM and injected resource results only. No microphone or downloads.
final class DevicePipelineTests: XCTestCase {
    func testFastCaptionsAreDefaultAndBothModesStreamPreviews() async {
        let fast = await MainActor.run { MeetingModel().fastCaptions }
        XCTAssertTrue(fast)
        XCTAssertEqual(SpeechResources.reportingOptions(fast: fast), [.volatileResults, .fastResults])
        XCTAssertEqual(SpeechResources.reportingOptions(fast: false), [.volatileResults])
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
            XCTAssertEqual(model.translationStatus, "已安装")
            XCTAssertNil(model.translationError)
        }
    }

    func testPreparationFailureAllowsRetry() async {
        let model = await MeetingModel()
        await model.prepareTranslationResources { throw AppFailure("测试错误") }
        await MainActor.run {
            XCTAssertFalse(model.busy)
            XCTAssertNotNil(model.translationError)
        }
        await model.prepareTranslationResources { .installed }
        await MainActor.run {
            XCTAssertFalse(model.busy)
            XCTAssertNil(model.translationError)
            XCTAssertEqual(model.translationStatus, "已安装")
        }
    }
}
#endif
