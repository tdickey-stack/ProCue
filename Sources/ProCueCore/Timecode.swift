import Foundation

public enum FrameRate: String, Codable, CaseIterable, Identifiable, Sendable {
    case fps23976, fps24, fps25, fps2997, fps2997Drop, fps30
    case fps47952, fps48, fps50, fps5994, fps5994Drop, fps60
    public var id: String { rawValue }
    public var nominal: Int {
        switch self {
        case .fps23976, .fps24: 24
        case .fps25: 25
        case .fps2997, .fps2997Drop, .fps30: 30
        case .fps47952, .fps48: 48
        case .fps50: 50
        case .fps5994, .fps5994Drop, .fps60: 60
        }
    }
    public var fps: Double {
        switch self {
        case .fps23976, .fps2997, .fps2997Drop, .fps47952, .fps5994, .fps5994Drop:
            Double(nominal) * 1000 / 1001
        default: Double(nominal)
        }
    }
    public var isDrop: Bool { self == .fps2997Drop || self == .fps5994Drop }
    public var droppedLabelsPerMinute: Int { isDrop ? nominal / 15 : 0 }
    public var framesPerDay: Int { nominal * 86_400 - droppedLabelsPerMinute * 1296 }
    /// Standard LTC carries one word per pair of frames above 30 fps.
    public var ltcRate: FrameRate {
        switch self {
        case .fps47952: .fps23976
        case .fps48: .fps24
        case .fps50: .fps25
        case .fps5994: .fps2997
        case .fps5994Drop: .fps2997Drop
        case .fps60: .fps30
        default: self
        }
    }
    public var ltcFrameMultiplier: Int { nominal > 30 ? 2 : 1 }
    public static var ltcRates: [FrameRate] { allCases.filter { $0.nominal <= 30 } }
    public func frameNumberFromLTC(hours: Int, minutes: Int, seconds: Int, frames: Int) throws -> Int {
        try Timecode(hours: hours, minutes: minutes, seconds: seconds, frames: frames, rate: ltcRate).frameNumber * ltcFrameMultiplier
    }
    public var title: String {
        switch self {
        case .fps23976: return "23.976 fps"
        case .fps24: return "24 fps"
        case .fps25: return "25 fps"
        case .fps2997: return "29.97 NDF"
        case .fps2997Drop: return "29.97 DF"
        case .fps30: return "30 fps"
        case .fps47952: return "47.952 fps"
        case .fps48: return "48 fps"
        case .fps50: return "50 fps"
        case .fps5994: return "59.94 NDF"
        case .fps5994Drop: return "59.94 DF"
        case .fps60: return "60 fps"
        }
    }
}

public struct Timecode: Equatable, Sendable {
    public let hours: Int
    public let minutes: Int
    public let seconds: Int
    public let frames: Int
    public let rate: FrameRate

    public init(hours: Int, minutes: Int, seconds: Int, frames: Int, rate: FrameRate) throws {
        guard (0..<24).contains(hours), (0..<60).contains(minutes), (0..<60).contains(seconds),
              (0..<rate.nominal).contains(frames) else { throw ProCueError.invalidTimecode }
        guard !(rate.isDrop && minutes % 10 != 0 && seconds == 0 && frames < rate.droppedLabelsPerMinute) else {
            throw ProCueError.droppedLabel
        }
        self.hours = hours; self.minutes = minutes; self.seconds = seconds; self.frames = frames; self.rate = rate
    }

    public init(_ text: String, rate: FrameRate) throws {
        let parts = text.replacingOccurrences(of: ";", with: ":").split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let h = Int(parts[0]), let m = Int(parts[1]), let s = Int(parts[2]), let f = Int(parts[3]) else {
            throw ProCueError.invalidTimecode
        }
        try self.init(hours: h, minutes: m, seconds: s, frames: f, rate: rate)
    }

    public init(frameNumber: Int, rate: FrameRate) {
        var n = ((frameNumber % rate.framesPerDay) + rate.framesPerDay) % rate.framesPerDay
        if rate.isDrop {
            let drop = rate.droppedLabelsPerMinute
            let perMinute = rate.nominal * 60 - drop
            let perTenMinutes = rate.nominal * 600 - drop * 9
            let tenMinutes = n / perTenMinutes, remainder = n % perTenMinutes
            n += tenMinutes * drop * 9 + (remainder >= drop ? drop * ((remainder - drop) / perMinute) : 0)
        }
        hours = n / (rate.nominal * 3600)
        minutes = n / (rate.nominal * 60) % 60
        seconds = n / rate.nominal % 60
        frames = n % rate.nominal
        self.rate = rate
    }

    public var frameNumber: Int {
        let totalMinutes = hours * 60 + minutes
        return ((hours * 3600 + minutes * 60 + seconds) * rate.nominal + frames)
            - rate.droppedLabelsPerMinute * (totalMinutes - totalMinutes / 10)
    }
    public var description: String {
        String(format: "%02d:%02d:%02d%@%02d", hours, minutes, seconds, rate.isDrop ? ";" : ":", frames)
    }
}

public enum ProCueError: LocalizedError {
    case invalidTimecode, droppedLabel, invalidShow(String), api(String)
    public var errorDescription: String? {
        switch self {
        case .invalidTimecode: return "Enter a valid HH:MM:SS:FF timecode for the selected frame rate."
        case .droppedLabel: return "Drop-frame skips labels 00–01 at 29.97 fps, or 00–03 at 59.94 fps, at each minute except every tenth minute."
        case .invalidShow(let reason): return "Cannot load show: \(reason)"
        case .api(let reason): return reason
        }
    }
}
