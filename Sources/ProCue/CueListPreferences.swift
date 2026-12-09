import Foundation
import ProCueCore

/// Local display preferences; changing the view never edits the show or its undo history.
struct CueListPreferences {
    let defaults: UserDefaults
    var sort: CueListSort {
        get { defaults.string(forKey: "cueListSort").flatMap(CueListSort.init(rawValue:)) ?? .playlist }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "cueListSort") }
    }
    var playlist: PresentationPlaylist? {
        get { defaults.data(forKey: "cueListPlaylist").flatMap { try? JSONDecoder().decode(PresentationPlaylist.self, from: $0) } }
        nonmutating set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: "cueListPlaylist") }
            else { defaults.removeObject(forKey: "cueListPlaylist") }
        }
    }
}
