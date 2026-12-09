import Foundation

public struct PresentationIdentity: Codable, Equatable, Sendable {
    public let uuid: String
    public let name: String
}
public struct PlaylistReference: Codable, Equatable, Hashable, Sendable {
    public let playlistID: String
    public let itemID: String
    public init(playlistID: String, itemID: String) { self.playlistID = playlistID; self.itemID = itemID }
}
public struct Presentation: Decodable, Sendable {
    public let id: PresentationIdentity
    public let groups: [SlideGroup]
    public let arrangements: [PresentationArrangement]?
    public let current_arrangement: String?
    public private(set) var playlist: PlaylistReference?
    private var arrangementOverride: String?
    private enum CodingKeys: String, CodingKey { case id, groups, arrangements, current_arrangement }
    public var arrangementID: String? { arrangementOverride ?? current_arrangement }
    public var arrangementName: String { arrangements?.first { $0.id.uuid == arrangementID }?.id.name ?? "Master" }
    public func selecting(arrangementID: String?, playlist: PlaylistReference? = nil) throws -> Self {
        var result = self
        result.arrangementOverride = arrangementID
        result.playlist = playlist
        if let id = result.arrangementID, let arrangements, !arrangements.isEmpty {
            guard let arrangement = arrangements.first(where: { $0.id.uuid == id }) else {
                throw ProCueError.api("The selected arrangement is no longer available in \(self.id.name). Select the arrangement again in ProPresenter.")
            }
            let ids = groups.compactMap(\.uuid)
            guard Set(ids).count == ids.count, arrangement.groups.allSatisfy({ ids.contains($0) }) else {
                throw ProCueError.api("ProPresenter returned an incomplete arrangement for \(self.id.name). Reload the presentation before recording.")
            }
        } else if let id = arrangementID, id != self.id.uuid {
            throw ProCueError.api("ProPresenter did not supply the groups for the selected arrangement in \(self.id.name).")
        }
        return result
    }
    public var slides: [PresentationSlide] {
        let ordered: [SlideGroup]
        if let arrangement = arrangements?.first(where: { $0.id.uuid == arrangementID }) {
            ordered = arrangement.groups.compactMap { id in groups.first { $0.uuid == id } }
        } else { ordered = groups }
        var index = 0
        return ordered.flatMap { group in
            group.slides.map { slide in
                defer { index += 1 }
                return PresentationSlide(index: index, group: group.name, text: slide.text, label: slide.label, enabled: slide.enabled)
            }
        }
    }
    public func target(at index: Int) throws -> SlideTarget {
        guard slides.indices.contains(index), slides[index].enabled else { throw ProCueError.api("The requested slide is missing or disabled.") }
        return SlideTarget(presentationID: id.uuid, presentationName: id.name, slideIndex: index,
                           arrangementID: arrangementID, arrangementName: arrangementName, playlist: playlist)
    }
    public func hasSameSelection(as other: Self) -> Bool {
        id == other.id && arrangementID == other.arrangementID && playlist == other.playlist && slides == other.slides
    }
    public static func decodeAPIResponse(_ data: Data) throws -> Presentation {
        try JSONDecoder().decode(PresentationResponse.self, from: data).presentation
    }
}
private struct PresentationResponse: Decodable {
    let presentation: Presentation
    private enum CodingKeys: String, CodingKey { case presentation }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.presentation) {
            guard let value = try container.decodeIfPresent(Presentation.self, forKey: .presentation) else {
                throw ProCueError.api("ProPresenter is connected but returned no presentation. Select a presentation in ProPresenter.")
            }
            presentation = value
        } else { presentation = try Presentation(from: decoder) }
    }
}
public struct PresentationArrangement: Decodable, Sendable {
    public let id: PresentationIdentity
    public let groups: [String]
}
public struct SlideGroup: Decodable, Sendable {
    public let uuid: String?
    public let name: String
    public let slides: [APISlide]
}
public struct APISlide: Decodable, Sendable {
    public let text: String
    public let label: String
    public let enabled: Bool
    private enum CodingKeys: String, CodingKey { case text, label, enabled }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Active and UUID endpoints disagree on empty-slide text ("" versus a carriage return).
        text = try values.decode(String.self, forKey: .text)
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        label = try values.decode(String.self, forKey: .label)
        enabled = try values.decode(Bool.self, forKey: .enabled)
    }
}
public struct PresentationSlide: Identifiable, Equatable, Sendable {
    public var id: Int { index }
    public let index: Int
    public let group: String
    public let text: String
    public let label: String
    public let enabled: Bool
    public var title: String { label.isEmpty ? (text.isEmpty ? "Slide \(index + 1)" : String(text.prefix(80))) : label }
}
public enum SlideNavigation {
    public static func next(in slides: [PresentationSlide], after index: Int?) -> PresentationSlide? {
        slides.first { $0.enabled && $0.index > (index ?? -1) }
    }
    public static func previous(in slides: [PresentationSlide], before index: Int?) -> PresentationSlide? {
        guard let index else { return nil }
        return slides.last { $0.enabled && $0.index < index }
    }
}
struct PlaylistSelection: Decodable, Equatable, Sendable {
    let playlist: PresentationIdentity?
    let item: PresentationIdentity?
    let playlist_item: PlaylistItem?
}
public struct PresentationPlaylist: Codable, Equatable, Sendable {
    public let id: PresentationIdentity
    public let songs: [PlaylistSong]
}
public struct PlaylistSong: Identifiable, Codable, Equatable, Sendable {
    public let reference: PlaylistReference
    public let index: Int
    public let name: String
    public let presentationID: String
    public let arrangementID: String
    public let arrangementName: String
    public var id: String { reference.itemID }
    public var target: SlideTarget {
        SlideTarget(presentationID: presentationID, presentationName: name, slideIndex: 0,
                    arrangementID: arrangementID, arrangementName: arrangementName, playlist: reference)
    }
}
struct PlaylistContents: Decodable, Sendable { let id: PresentationIdentity; let items: [PlaylistItem] }
struct PlaylistItem: Decodable, Equatable, Sendable {
    struct Identity: Decodable, Equatable, Sendable { let uuid: String; let name: String; let index: Int }
    struct Info: Decodable, Equatable, Sendable {
        let presentation_uuid: String
        let arrangement_uuid: String?
        let arrangement_name: String?
    }
    let id: Identity
    let type: String?
    let presentation_info: Info?
    let destination: String?
}
