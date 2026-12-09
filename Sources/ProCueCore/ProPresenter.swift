import Foundation

public struct ProPresenterHTTPError: LocalizedError {
    public let statusCode: Int
    public let path: String
    public var errorDescription: String? {
        "ProPresenter returned HTTP \(statusCode) for \(path). The requested API resource may be unavailable."
    }
}
public struct SlideStatus: Decodable, Equatable, Sendable {
    public let presentation_index: Position?
    public struct Position: Decodable, Equatable, Sendable {
        public let index: Int
        public let presentation_id: PresentationIdentity
        public var target: SlideTarget {
            SlideTarget(presentationID: presentation_id.uuid, presentationName: presentation_id.name, slideIndex: index)
        }
    }
}

/// Restricts requests to loopback, ignores system proxies, rejects redirects, and never retries a trigger.
public final class ProPresenterClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public let port: Int
    private var session: URLSession!
    public init(port: Int) {
        self.port = port
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 86_400
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.connectionProxyDictionary = [:]
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }
    public func close() { session.invalidateAndCancel() }
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    public func url(for path: String) throws -> URL {
        guard (1...65535).contains(port), path.hasPrefix("/"), !path.contains(".."),
              let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { throw ProCueError.api("Invalid local API port or path.") }
        return url
    }
    public func request(_ path: String, timeout: TimeInterval = 2) async throws -> Data {
        var request = URLRequest(url: try url(for: path)); request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ProPresenterHTTPError(statusCode: code, path: path)
        }
        return data
    }
    public func version() async throws -> String {
        struct Version: Decodable { let host_description: String; let api_version: String }
        let data: Data
        do {
            data = try await request("/version")
        } catch let error as URLError where error.code != .cancelled {
            throw ProCueError.api("Could not reach ProPresenter's HTTP API at 127.0.0.1:\(port). In ProPresenter Settings → Network, enable Network and copy the main Port value into ProCue. The separate TCP/IP port uses a different protocol. (\(error.localizedDescription))")
        } catch let error as ProPresenterHTTPError {
            throw ProCueError.api("Port \(port) returned HTTP \(error.statusCode) for the ProPresenter version check. Verify the main Network Port in ProPresenter Settings and that Network is enabled.")
        }
        let version: Version
        do { version = try JSONDecoder().decode(Version.self, from: data) }
        catch { throw ProCueError.api("Port \(port) responded, but not with ProPresenter HTTP API information. Use the main Network Port in ProPresenter Settings, rather than the separate TCP/IP port.") }
        guard version.api_version == "v1" else { throw ProCueError.api("Unsupported ProPresenter API: \(version.api_version)") }
        return version.host_description
    }
    private func selection(_ path: String) async throws -> PlaylistSelection? {
        do {
            let value = try JSONDecoder().decode(PlaylistSelection.self, from: await request(path))
            return value.playlist?.uuid.isEmpty == false && value.item?.uuid.isEmpty == false ? value : nil
        } catch let error as ProPresenterHTTPError where error.statusCode == 404 { return nil }
    }
    private func playlistItem(_ reference: PlaylistReference) async throws -> PlaylistItem {
        guard UUID(uuidString: reference.playlistID) != nil, UUID(uuidString: reference.itemID) != nil else {
            throw ProCueError.api("Invalid playlist cue target.")
        }
        let contents = try JSONDecoder().decode(PlaylistContents.self, from: await request("/v1/playlist/\(reference.playlistID)"))
        guard contents.id.uuid == reference.playlistID,
              let item = contents.items.first(where: { $0.id.uuid == reference.itemID }) else {
            throw ProCueError.api("The recorded playlist item is no longer available. Reload the presentation and update its cues.")
        }
        return item
    }
    /// Browsing reads the selected playlist without selecting or triggering any item.
    public func focusedPlaylist() async throws -> PresentationPlaylist {
        let focused = try JSONDecoder().decode(PlaylistSelection.self, from: await request("/v1/playlist/focused"))
        guard let identity = focused.playlist, UUID(uuidString: identity.uuid) != nil else {
            throw ProCueError.api("Select a presentation playlist in ProPresenter, then click Refresh Playlist.")
        }
        let contents = try JSONDecoder().decode(PlaylistContents.self, from: await request("/v1/playlist/\(identity.uuid)"))
        let after = try JSONDecoder().decode(PlaylistSelection.self, from: await request("/v1/playlist/focused"))
        guard contents.id.uuid == identity.uuid, after.playlist?.uuid == identity.uuid else {
            throw ProCueError.api("The selected playlist changed while loading. Click Refresh Playlist.")
        }
        let songs = contents.items.compactMap { item -> PlaylistSong? in
            guard item.type == nil || item.type == "presentation",
                  item.destination == nil || item.destination == "presentation",
                  let info = item.presentation_info, UUID(uuidString: info.presentation_uuid) != nil,
                  UUID(uuidString: item.id.uuid) != nil else { return nil }
            return PlaylistSong(reference: PlaylistReference(playlistID: identity.uuid, itemID: item.id.uuid),
                                index: item.id.index, name: item.id.name, presentationID: info.presentation_uuid,
                                arrangementID: info.arrangement_uuid ?? info.presentation_uuid,
                                arrangementName: info.arrangement_name ?? "Master")
        }
        return PresentationPlaylist(id: contents.id, songs: songs)
    }
    private func applying(_ selection: PlaylistSelection?, to presentation: Presentation) async throws -> Presentation {
        guard let selection, let playlist = selection.playlist, let item = selection.item else {
            return try presentation.selecting(arrangementID: presentation.current_arrangement)
        }
        let reference = PlaylistReference(playlistID: playlist.uuid, itemID: item.uuid)
        let detail: PlaylistItem
        if let embedded = selection.playlist_item { detail = embedded }
        else { detail = try await playlistItem(reference) }
        guard detail.presentation_info?.presentation_uuid == presentation.id.uuid else {
            // Focus can be in the library while a different playlist remains selected.
            return try presentation.selecting(arrangementID: presentation.current_arrangement)
        }
        guard detail.destination == nil || detail.destination == "presentation" else {
            throw ProCueError.api("Select a presentation-layer item to record slide cues.")
        }
        return try presentation.selecting(arrangementID: detail.presentation_info?.arrangement_uuid ?? presentation.id.uuid, playlist: reference)
    }
    public func focusedPresentation() async throws -> Presentation {
        let id = try JSONDecoder().decode(PresentationIdentity.self, from: await request("/v1/presentation/focused"))
        let context = try await selection("/v1/playlist/focused")
        do {
            let result = try await applying(context, to: presentation(id: id.uuid))
            let after = try JSONDecoder().decode(PresentationIdentity.self, from: await request("/v1/presentation/focused"))
            let contextAfter = try await selection("/v1/playlist/focused")
            guard id == after, context == contextAfter else { throw ProCueError.api("ProPresenter selection changed while loading. Try again.") }
            return result
        } catch let error as ProPresenterHTTPError where error.statusCode == 404 {
            throw ProCueError.api("ProPresenter is connected and identifies “\(id.name)”, but its API cannot return that presentation (HTTP 404). When safe, quit and reopen ProPresenter, select the presentation, then try Load Focused again.")
        }
    }
    public func presentation(id: String) async throws -> Presentation {
        guard UUID(uuidString: id) != nil else { throw ProCueError.api("Presentation UUID is invalid.") }
        return try Presentation.decodeAPIResponse(await request("/v1/presentation/\(id)"))
    }
    public func activePresentation() async throws -> Presentation {
        struct Active: Decodable { let presentation: PlaylistSelection? }
        let value = try Presentation.decodeAPIResponse(await request("/v1/presentation/active"))
        let context = try JSONDecoder().decode(Active.self, from: await request("/v1/playlist/active")).presentation
        let result = try await applying(context, to: value)
        guard result.arrangementID == value.current_arrangement else {
            throw ProCueError.api("The active arrangement changed while reading ProPresenter. Re-arm recording after the selection settles.")
        }
        return result
    }
    public func status() async throws -> SlideStatus {
        try JSONDecoder().decode(SlideStatus.self, from: await request("/v1/presentation/slide_index"))
    }
    private func checkedItem(for target: SlideTarget) async throws -> PlaylistItem? {
        guard let reference = target.playlist else { return nil }
        let item = try await playlistItem(reference)
        guard item.presentation_info?.presentation_uuid == target.presentationID,
              (item.presentation_info?.arrangement_uuid ?? target.presentationID) == target.arrangementID,
              item.destination == nil || item.destination == "presentation" else {
            throw ProCueError.api("The playlist presentation or arrangement for “\(target.presentationName)” has changed. Reload it and update its cues before continuing.")
        }
        return item
    }
    public func resolvedPresentation(for target: SlideTarget) async throws -> Presentation {
        _ = try await checkedItem(for: target)
        let value = try await presentation(id: target.presentationID)
        if target.playlist == nil, let expected = target.arrangementID, expected != value.current_arrangement {
            throw ProCueError.api("Select the recorded arrangement “\(target.arrangementName ?? "")” for \(target.presentationName) in ProPresenter before following.")
        }
        return try value.selecting(arrangementID: target.arrangementID ?? value.current_arrangement, playlist: target.playlist)
    }
    public func validate(_ target: SlideTarget) async throws {
        _ = try await resolvedPresentation(for: target).target(at: target.slideIndex)
    }
    /// `shouldSend` runs after resolving the arrangement, immediately before output.
    /// Follow uses it to discard a cue superseded while the API was responding.
    @discardableResult public func trigger(_ target: SlideTarget, preparationLimit: TimeInterval = 0.15,
                                          timeout: TimeInterval = 0.4,
                                          shouldSend: (@Sendable () async -> Bool)? = nil) async throws -> Bool {
        let preparationStarted = ProcessInfo.processInfo.systemUptime
        guard UUID(uuidString: target.presentationID) != nil, (0..<100_000).contains(target.slideIndex) else { throw ProCueError.api("Invalid slide target.") }
        let path: String
        if let reference = target.playlist, let item = try await checkedItem(for: target) {
            // Resolve the item UUID at execution time so playlist reordering cannot redirect a cue.
            path = "/v1/playlist/\(reference.playlistID)/\(item.id.index)/\(target.slideIndex)/trigger"
        } else {
            if target.arrangementID != nil { try await validate(target) }
            path = "/v1/presentation/\(target.presentationID)/\(target.slideIndex)/trigger"
        }
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.systemUptime - preparationStarted < preparationLimit else {
            throw ProCueError.api("Resolving the cue target took too long. No slide was triggered; check ProPresenter and re-arm.")
        }
        if let shouldSend, !(await shouldSend()) { return false }
        try Task.checkCancellation()
        _ = try await request(path, timeout: timeout)
        return true
    }
    public func observeSlides(_ receive: @escaping @Sendable (SlideStatus) async -> Void) async throws {
        var request = URLRequest(url: try url(for: "/v1/presentation/slide_index?chunked=true"))
        request.timeoutInterval = 86_400
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ProCueError.api("ProPresenter slide event stream is unavailable.") }
        // Official API separates JSON updates with CRLF CRLF. AsyncLineSequence omits empty lines.
        var buffer = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            buffer += line
            guard buffer.utf8.count < 1_000_000 else { throw ProCueError.api("Invalid slide event stream.") }
            if let data = buffer.data(using: .utf8), let status = try? JSONDecoder().decode(SlideStatus.self, from: data) {
                await receive(status); buffer = ""
            }
        }
        throw ProCueError.api("ProPresenter slide event stream closed. Reconnect before recording.")
    }
}
