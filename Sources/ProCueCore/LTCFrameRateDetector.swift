import Foundation

/// Uses audio sample positions, never callback arrival times. A two-second window
/// separates the 1000/1001 rates from integer rates. Ambiguous or off-speed signals
/// remain unlocked. Auto detects the LTC word rate, not a high-rate picture format.
public struct LTCFrameRateDetector: Sendable {
    private var ends: [Int64] = []
    private var lastEnd: Int64?
    private var sampleRate = 0.0
    private var dropFrame = false
    private var referenceFPS = 0.0
    private var reacquireRate: FrameRate?
    public private(set) var rate: FrameRate?
    public private(set) var measuredFPS: Double?
    public private(set) var generation: UInt64 = 0

    public init() {}
    public mutating func reset(preservingRate: Bool = false) {
        let known = preservingRate ? (rate ?? reacquireRate) : nil
        let nextGeneration = generation &+ 1
        self = Self(); reacquireRate = known; generation = nextGeneration
    }

    @discardableResult public mutating func observe(sampleStart: Int64, sampleEnd: Int64,
                                                  sampleRate: Double, dropFrame: Bool) -> FrameRate? {
        guard sampleRate.isFinite, sampleRate > 0, sampleEnd >= sampleStart else { reset(); return nil }
        let instantaneous = sampleRate / Double(sampleEnd - sampleStart + 1)
        guard (22...32).contains(instantaneous) else { reset(); return nil }
        if (self.sampleRate != 0 && self.sampleRate != sampleRate) || (lastEnd != nil && self.dropFrame != dropFrame) ||
            (lastEnd.map { sampleEnd <= $0 || abs(Double(sampleStart - $0 - 1)) > sampleRate * 0.005 } ?? false) ||
            (referenceFPS > 0 && abs(instantaneous - referenceFPS) / referenceFPS > 0.015) {
            reset()
        }
        self.sampleRate = sampleRate; self.dropFrame = dropFrame
        if referenceFPS == 0 { referenceFPS = instantaneous }
        lastEnd = sampleEnd
        ends.append(sampleEnd)
        // Retain just over two seconds so fractional rates always get a full window.
        while ends.count > 2 && Double(sampleEnd - ends[1]) / sampleRate >= 2 { ends.removeFirst() }
        let duration = Double(sampleEnd - ends[0]) / sampleRate
        guard duration >= (reacquireRate == nil ? 2 : 0.25) else { rate = nil; measuredFPS = nil; return nil }
        let measured = Double(ends.count - 1) / duration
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
