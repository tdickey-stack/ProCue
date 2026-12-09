import Testing
import Foundation
import AudioBridge
import CLTC
import ProCueCore

struct DecoderTests {
    @Test func testGeneratedLTCThroughProductionDecoder() throws {
        for rate in FrameRate.ltcRates {
            for sampleRate in [44_100.0, 48_000.0, 96_000.0] {
                let standard = rate == .fps25 ? LTC_TV_625_50 : rate.nominal == 24 ? LTC_TV_FILM_24 : LTC_TV_525_60
                let encoder = try requireValue(ltc_encoder_create(sampleRate, rate.fps, standard, 0))
                let input = try requireValue(pc_input_create())
                defer { ltc_encoder_free(encoder); pc_input_destroy(input) }
                expectEqual(pc_input_prepare_decoder(input, sampleRate, 30), 1)
                var initial = SMPTETimecode(); initial.hours = 1
                ltc_encoder_set_timecode(encoder, &initial)
                var raw = LTCFrame(); ltc_encoder_get_frame(encoder, &raw); raw.dfbit = rate.isDrop ? 1 : 0; ltc_encoder_set_frame(encoder, &raw)
                var decoded: [Int] = []
                var detector = LTCFrameRateDetector()
                var detected = Set<FrameRate>()
                for _ in 0..<120 {
                    ltc_encoder_encode_frame(encoder)
                    var bytes: UnsafeMutablePointer<UInt8>?
                    let count = Int(ltc_encoder_get_bufferptr(encoder, &bytes, 1))
                    let buffer = try requireValue(bytes)
                    var floats = (0..<count).map { (Float(buffer[$0]) - 128) / 128 * 0.6 }
                    // Irregular CoreAudio-style chunks verify decoding across callback boundaries.
                    var offset = 0
                    while offset < floats.count {
                        let size = min(257, floats.count - offset)
                        floats.withUnsafeMutableBufferPointer { pc_input_feed(input, $0.baseAddress! + offset, size) }
                        offset += size
                        var frame = PCFrame()
                        while pc_input_read(input, &frame) == 1 {
                            expectEqual(frame.dropFrame != 0, rate.isDrop)
                            expectEqual(frame.reverse, 0)
                            // The first word can include the decoder's acquisition edge.
                            // Once acquired, individual words and the long-window detector must agree.
                            if decoded.count > 0 { expectEqual(frame.measuredFPS, rate.fps, accuracy: 0.1) }
                            let tc = try Timecode(hours: Int(frame.hours), minutes: Int(frame.minutes), seconds: Int(frame.seconds), frames: Int(frame.frames), rate: rate)
                            decoded.append(tc.frameNumber)
                            if let value = detector.observe(sampleStart: frame.sampleStart, sampleEnd: frame.sampleEnd,
                                                            sampleRate: frame.sampleRate, dropFrame: frame.dropFrame != 0) {
                                detected.insert(value)
                            }
                        }
                    }
                    ltc_encoder_inc_timecode(encoder)
                }
                expectGreaterThan(decoded.count, 110, "\(rate) at \(sampleRate)")
                for pair in zip(decoded, decoded.dropFirst()) { expectEqual(pair.1 - pair.0, 1) }
                expectEqual(pc_input_overruns(input), 0)
                expectEqual(detected, [rate])
            }
        }
    }
    @Test func testSilenceDoesNotProduceTimecode() throws {
        let input = try requireValue(pc_input_create()); defer { pc_input_destroy(input) }
        expectEqual(pc_input_prepare_decoder(input, 48000, 30), 1)
        var silence = [Float](repeating: 0, count: 48000)
        silence.withUnsafeMutableBufferPointer { pc_input_feed(input, $0.baseAddress, $0.count) }
        var frame = PCFrame(); expectEqual(pc_input_read(input, &frame), 0)
    }
}
