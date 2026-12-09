import Testing
import Foundation
@testable import ProCueCore

struct APITests {
    @Test func testDocumentedSlideStatusShape() throws {
        let json = #"{"presentation_index":{"index":3,"presentation_id":{"uuid":"773A1322-AF64-4A04-B471-71DA0D553489","name":"Christmas","index":0}}}"#
        let status = try JSONDecoder().decode(SlideStatus.self, from: Data(json.utf8))
        expectEqual(status.presentation_index?.target.slideIndex, 3)
        expectEqual(status.presentation_index?.target.presentationName, "Christmas")
        let cleared = try JSONDecoder().decode(SlideStatus.self, from: Data(#"{"presentation_index":null}"#.utf8))
        expectNil(cleared.presentation_index)
    }
    @Test func testPresentationGroupsPreserveDisabledSlideIndexes() throws {
        let json = #"{"id":{"uuid":"773A1322-AF64-4A04-B471-71DA0D553489","name":"Song"},"groups":[{"name":"Verse","slides":[{"text":"One","label":"","enabled":true},{"text":"Two","label":"","enabled":false}]},{"name":"Chorus","slides":[{"text":"Three","label":"Chorus","enabled":true}]}]}"#
        let presentation = try Presentation.decodeAPIResponse(Data(json.utf8))
        expectEqual(presentation.slides.map(\.index), [0, 1, 2])
        expectEqual(presentation.slides.last?.title, "Chorus")
    }
    @Test func testWrappedPresentationMatchesInstalledProPresenter() throws {
        let json = #"{"presentation":{"id":{"uuid":"D7FC432B-00D0-4559-8CC4-A1E3F7D3E8FA","name":"Countdown Clock","index":1},"groups":[{"name":"Intro","slides":[{"text":"","label":"Countdown","enabled":true}]}],"destination":"presentation","total_cues":1}}"#
        let presentation = try Presentation.decodeAPIResponse(Data(json.utf8))
        expectEqual(presentation.id.name, "Countdown Clock")
        expectEqual(presentation.slides.count, 1)
        expectThrows(try Presentation.decodeAPIResponse(Data(#"{"presentation":null}"#.utf8)))
    }
    @Test func testLoopbackOnlyAndInvalidPort() throws {
        let client = ProPresenterClient(port: 50001); defer { client.close() }
        expectEqual(try client.url(for: "/version").host, "127.0.0.1")
        expectThrows(try client.url(for: "https://example.com"))
        let invalid = ProPresenterClient(port: 70000); defer { invalid.close() }
        expectThrows(try invalid.url(for: "/version"))
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROCUE_TEST_PORT"] != nil)) func testLocalHTTPIntegration() async throws {
        guard let portString = ProcessInfo.processInfo.environment["PROCUE_TEST_PORT"], let port = Int(portString) else {
            throw ProCueError.api("Run Scripts/test.sh for local HTTP integration.")
        }
        let client = ProPresenterClient(port: port); defer { client.close() }
        let version = try await client.version(); expectEqual(version, "ProPresenter mock")
        let presentation = try await client.focusedPresentation(); expectEqual(presentation.slides.count, 3)
        let target = SlideTarget(presentationID: presentation.id.uuid, presentationName: presentation.id.name, slideIndex: 2)
        try await client.trigger(target)
        let status = try await client.status(); expectEqual(status.presentation_index?.target, target)
        do { _ = try await client.request("/bad"); recordFailure("Expected HTTP failure") } catch { expectTrue(error.localizedDescription.contains("404")) }
        do { _ = try await client.request("/redirect"); recordFailure("Expected redirect rejection") } catch { expectTrue(error.localizedDescription.contains("302")) }
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROCUE_TEST_PORT"] != nil)) func testEventStreamAcrossFragmentedChunks() async throws {
        guard let value = ProcessInfo.processInfo.environment["PROCUE_TEST_PORT"], let port = Int(value) else { throw ProCueError.api("Run Scripts/test.sh.") }
        let client = ProPresenterClient(port: port); defer { client.close() }
        actor Recorder {
            var values: [Int] = []
            func append(_ status: SlideStatus) { if let n = status.presentation_index?.index { values.append(n) } }
        }
        let recorder = Recorder()
        do { try await client.observeSlides { await recorder.append($0) } } catch { }
        let values = await recorder.values
        expectEqual(values, [0, 1, 2])
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROCUE_TEST_TCP_PORT"] != nil)) func testRawTCPPortExplainsHTTPMismatch() async throws {
        let port = try requireValue(ProcessInfo.processInfo.environment["PROCUE_TEST_TCP_PORT"].flatMap(Int.init))
        let client = ProPresenterClient(port: port); defer { client.close() }
        do { _ = try await client.version(); recordFailure("A raw TCP endpoint is not an HTTP connection.") }
        catch {
            expectTrue(error.localizedDescription.contains("HTTP API"))
            expectTrue(error.localizedDescription.contains("TCP/IP"))
            expectTrue(error.localizedDescription.contains(String(port)))
        }
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROCUE_REAL_API_PORT"] != nil)) func testReadOnlyRealProPresenter() async throws {
        let port = try requireValue(ProcessInfo.processInfo.environment["PROCUE_REAL_API_PORT"].flatMap(Int.init))
        let uuid = try requireValue(ProcessInfo.processInfo.environment["PROCUE_REAL_PRESENTATION_UUID"])
        let client = ProPresenterClient(port: port); defer { client.close() }
        // Only /version and presentation retrieval; never trigger anything on the real application.
        let version = try await client.version()
        expectTrue(version.contains("ProPresenter"))
        let presentation = try await client.presentation(id: uuid)
        expectEqual(presentation.id.uuid, uuid)
        expectFalse(presentation.slides.isEmpty)
    }
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PROCUE_TEST_MISSING_PORT"] != nil)) func testFocusedLookupFailurePreservesWorkingConnection() async throws {
        let port = try requireValue(ProcessInfo.processInfo.environment["PROCUE_TEST_MISSING_PORT"].flatMap(Int.init))
        let client = ProPresenterClient(port: port); defer { client.close() }
        let versionBefore = try await client.version()
        expectEqual(versionBefore, "ProPresenter mock")
        do {
            _ = try await client.focusedPresentation()
            recordFailure("A focused identity alone must not be treated as a loaded presentation.")
        } catch {
            expectTrue(error.localizedDescription.contains("ProPresenter is connected"))
            expectTrue(error.localizedDescription.contains("Christmas"))
            expectTrue(error.localizedDescription.contains("HTTP 404"))
        }
        let versionAfter = try await client.version()
        expectEqual(versionAfter, "ProPresenter mock")
    }
}
