import SwiftUI
import ProCueCore

struct CueListSortOptions: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Picker("Sort Songs", selection: $model.cueListSort) {
            ForEach(CueListSort.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.inline)
        Divider()
        Text(model.cueListPlaylist?.id.name ?? "No playlist loaded")
        Text(model.cueListPlaylistStatus)
        Button(model.refreshingCueListPlaylist ? "Refreshing Playlist…" : "Refresh Playlist Order") {
            model.refreshCueListPlaylist()
        }.disabled(!model.connected || model.simulation || model.refreshingCueListPlaylist)
    }
}

struct CueListSortMenu: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Menu { CueListSortOptions(model: model) } label: {
            Label(model.cueListSort.shortTitle, systemImage: "arrow.up.arrow.down")
        }.fixedSize().controlSize(.small)
            .help("Sort songs by ProPresenter playlist or timecode. Cues within each song stay in timecode order. Unmatched songs appear last. \(model.cueListPlaylistStatus)")
            .accessibilityLabel("Cue list order: \(model.cueListSort.shortTitle)")
    }
}
