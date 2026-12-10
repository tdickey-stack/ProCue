import Foundation

public struct SlideTarget: Codable, Equatable, Hashable, Sendable {
    public var presentationID: String
    public var presentationName: String
    public var slideIndex: Int
    public var arrangementID: String?
    public var arrangementName: String?
    public var playlist: PlaylistReference?
    public init(presentationID: String, presentationName: String, slideIndex: Int, arrangementID: String? = nil, arrangementName: String? = nil, playlist: PlaylistReference? = nil) {
        self.presentationID = presentationID; self.presentationName = presentationName; self.slideIndex = slideIndex
        self.arrangementID = arrangementID; self.arrangementName = arrangementName; self.playlist = playlist
    }
}

public struct Cue: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var label: String
    public var frame: Int
    public var target: SlideTarget
    public var enabled: Bool
    public init(id: UUID = UUID(), label: String, frame: Int, target: SlideTarget, enabled: Bool = true) {
        self.id = id; self.label = label; self.frame = frame; self.target = target; self.enabled = enabled
    }
}

public struct CueShow: Codable, Equatable, Sendable {
    public var schemaVersion = 2
    public var name: String
    public var rate: FrameRate
    /// Positive values delay playback; negative values advance playback.
    public var playbackOffsetFrames = 0
    public var cues: [Cue]
    /// Optional so existing version 1/2 show files remain readable.
    public var timelineGrids: [String: TimelineGridSettings]?
    public init(name: String = "Untitled show", rate: FrameRate = .fps30, cues: [Cue] = []) {
        self.name = name; self.rate = rate; self.cues = cues
    }
    public var sortedCues: [Cue] {
        // Preserve insertion order when timestamps match.
        cues.enumerated().sorted { $0.element.frame == $1.element.frame ? $0.offset < $1.offset : $0.element.frame < $1.element.frame }.map(\.element)
    }
    /// Latency compensation cannot move an opening cue before the timecode day.
    public func playbackFrame(for cue: Cue) -> Int { max(0, cue.frame + playbackOffsetFrames) }
    public var zeroLimitedCueCount: Int {
        cues.filter { $0.enabled && $0.frame + playbackOffsetFrames < 0 }.count
    }
    public func validate() throws {
        guard [1, 2].contains(schemaVersion) else { throw ProCueError.invalidShow("unsupported file version \(schemaVersion).") }
        guard cues.count <= 50_000, Set(cues.map(\.id)).count == cues.count else {
            throw ProCueError.invalidShow("too many cues or duplicate cue IDs.")
        }
        guard (-300...300).contains(playbackOffsetFrames) else { throw ProCueError.invalidShow("playback offset exceeds 300 frames.") }
        if let timelineGrids {
            guard timelineGrids.count <= 50_000 else { throw ProCueError.invalidShow("too many timeline grids.") }
            for (key, grid) in timelineGrids {
                guard key.count <= 200 else { throw ProCueError.invalidShow("invalid timeline song key.") }
                try grid.validate(rate: rate)
            }
        }
        for cue in cues {
            guard (0..<rate.framesPerDay).contains(cue.frame), UUID(uuidString: cue.target.presentationID) != nil,
                  (0..<100_000).contains(cue.target.slideIndex) else {
                throw ProCueError.invalidShow("a cue has invalid timecode or slide information.")
            }
            if let arrangement = cue.target.arrangementID, UUID(uuidString: arrangement) == nil {
                throw ProCueError.invalidShow("a cue has an invalid arrangement ID.")
            }
            if let playlist = cue.target.playlist {
                guard UUID(uuidString: playlist.playlistID) != nil, UUID(uuidString: playlist.itemID) != nil,
                      cue.target.arrangementID != nil else { throw ProCueError.invalidShow("a cue has invalid playlist information.") }
            }
            guard cue.frame + playbackOffsetFrames < rate.framesPerDay else {
                throw ProCueError.invalidShow("an offset moves a cue outside the timecode day.")
            }
        }
    }
    public static func load(from url: URL) throws -> Self {
        let data = try Data(contentsOf: url)
        guard data.count <= 50_000_000 else { throw ProCueError.invalidShow("file exceeds 50 MB.") }
        var show = try JSONDecoder().decode(Self.self, from: data)
        try show.validate()
        show.schemaVersion = 2
        return show
    }
    public func save(to url: URL) throws {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
