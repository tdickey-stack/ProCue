import Foundation

/// Uses audio sample positions, never callback arrival times. A two-second window
/// separates the 1000/1001 rates from integer rates. Ambiguous or off-speed signals
/// remain unlocked. Auto detects the LTC word rate, not a high-rate picture format.
public struct LTCFrameRateDetector: Sendable {
    private struct Endpoint: Sendable {
        let sample: Int64
        let word: Int64
    }
    private var ends: [Endpoint] = []
    private var sampleRate = 0.0
    private var dropFrame = false
    private var referenceFPS = 0.0
    private var reacquireRate: FrameRate?
    public private(set) var rate: FrameRate?
    public private(set) var measuredFPS: Double?
    public private(set) var generation: UInt64 = 0
    public private(set) var bridgedWords = 0

    public init() {}
    public mutating func reset(preservingRate: Bool = false) {
        let known = preservingRate ? (rate ?? reacquireRate) : nil
        let nextGeneration = generation &+ 1
        self = Self(); reacquireRate = known; generation = nextGeneration
    }

    @discardableResult public mutating func observe(sampleStart: Int64, sampleEnd: Int64,
                                                  sampleRate: Double, dropFrame: Bool,
                                                  forwardWordDelta: Int? = nil) -> FrameRate? {
        bridgedWords = 0
        guard sampleRate.isFinite, sampleRate > 0, sampleEnd >= sampleStart else { reset(); return nil }
        // After a damaged sync word libltc can report an imprecise first start
        // edge. A locked follower can cross an isolated hole only when the two
        // measured end edges agree with the actual forward SMPTE label delta.
        // Count elapsed words in the rate window without inventing any frames.
        let lastEnd = ends.last?.sample
        var instantaneous = sampleRate / Double(sampleEnd - sampleStart + 1)
        guard (22...32).contains(instantaneous) else { reset(); return nil }
        if let delta = forwardWordDelta, (2...3).contains(delta),
           let rate, self.sampleRate == sampleRate, self.dropFrame == dropFrame,
           let first = ends.first, let last = ends.last, sampleStart > last.sample,
           last.word - first.word == Int64(ends.count - 1) {
            let elapsed = Double(sampleEnd - last.sample)
            let expected = Double(delta) * sampleRate / rate.fps
            if abs(elapsed - expected) <= max(3, sampleRate * 0.0001) {
                bridgedWords = delta - 1
                instantaneous = Double(delta) * sampleRate / elapsed
            }
        }
        if (self.sampleRate != 0 && self.sampleRate != sampleRate) || (lastEnd != nil && self.dropFrame != dropFrame) ||
            (bridgedWords == 0 && (lastEnd.map { sampleEnd <= $0 || abs(Double(sampleStart - $0 - 1)) > sampleRate * 0.005 } ?? false)) ||
            (referenceFPS > 0 && abs(instantaneous - referenceFPS) / referenceFPS > 0.015) {
            reset()
        }
        self.sampleRate = sampleRate; self.dropFrame = dropFrame
        if referenceFPS == 0 { referenceFPS = instantaneous }
        let word = (ends.last?.word ?? -1) + 1 + Int64(bridgedWords)
        ends.append(Endpoint(sample: sampleEnd, word: word))
        // Retain just over two seconds so fractional rates always get a full window.
        while ends.count > 2 && Double(sampleEnd - ends[1].sample) / sampleRate >= 2 { ends.removeFirst() }
        let duration = Double(sampleEnd - ends[0].sample) / sampleRate
        guard duration >= (reacquireRate == nil ? 2 : 0.25) else { rate = nil; measuredFPS = nil; return nil }
        let measured = Double(word - ends[0].word) / duration
        measuredFPS = measured
        let candidates = FrameRate.ltcRates.filter { $0.isDrop == dropFrame }.sorted {
            abs(measured - $0.fps) / $0.fps < abs(measured - $1.fps) / $1.fps
        }
        guard let nearest = candidates.first, abs(measured - nearest.fps) / nearest.fps < 0.00035 else {
            rate = nil; return nil
        }
        if let known = reacquireRate, nearest != known {
            reacquireRate = nil; rate = nil; return nil
        }
        rate = nearest
        return nearest
    }
}
