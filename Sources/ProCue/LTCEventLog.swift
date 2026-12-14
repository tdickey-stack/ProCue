import Foundation

/// A short, local signal history survives relaunch. Keep audio, cue content,
/// presentation names and device identifiers out of the saved file.
@MainActor final class LTCEventLog {
    private let file: URL
    private let writer = DispatchQueue(label: "ProCue.LTCEventLog", qos: .utility)
    private static let limit = 128
    private var lines: [String]
    private var lostAt: Double?
    private let formatter: ISO8601DateFormatter = {
        let result = ISO8601DateFormatter()
        result.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return result
    }()

    init(directory: URL) {
        file = directory.appendingPathComponent("LTC-events.log")
        let saved = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        lines = saved.split(separator: "\n").suffix(Self.limit).map(String.init)
    }
    var report: String { lines.isEmpty ? "No LTC events." : lines.joined(separator: "\n") }

    func record(_ message: String) {
        lines.append("\(formatter.string(from: Date()))  \(message)")
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        let snapshot = lines, url = file
        writer.async {
            do { try snapshot.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) }
            catch { NSLog("ProCue LTC event log could not be saved: %@", error.localizedDescription) }
        }
    }
    func lost(at now: Double, details: String) {
        lostAt = now
        record("LTC lock lost \(details)")
    }
    func locked(at now: Double, details: String) {
        let state = lostAt.map { "restored after \(Int(max(0, now - $0) * 1000)) ms" } ?? "acquired"
        lostAt = nil
        record("LTC lock \(state) \(details)")
    }
    func endInput() {
        lostAt = nil
        record("LTC input stopped.")
    }
    func flush() { writer.sync {} }
}
