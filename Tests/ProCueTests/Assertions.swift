import Foundation
import Testing

// Small helpers keep exhaustive timecode and decoder assertions readable. All report Swift Testing issues.
func expectEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, sourceLocation: SourceLocation = #_sourceLocation) {
    do { let a = try lhs(), b = try rhs(); #expect(a == b, sourceLocation: sourceLocation) }
    catch { Issue.record(error, sourceLocation: sourceLocation) }
}
func expectEqual(_ lhs: Double, _ rhs: Double, accuracy: Double, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(lhs - rhs) <= accuracy, sourceLocation: sourceLocation)
}
func expectThrows(_ expression: @autoclosure () throws -> some Any, sourceLocation: SourceLocation = #_sourceLocation) {
    do { _ = try expression(); Issue.record("Expected an error", sourceLocation: sourceLocation) } catch { }
}
func expectTrue(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) { #expect(value, sourceLocation: sourceLocation) }
func expectFalse(_ value: Bool, sourceLocation: SourceLocation = #_sourceLocation) { #expect(!value, sourceLocation: sourceLocation) }
func expectNil<T>(_ value: T?, sourceLocation: SourceLocation = #_sourceLocation) { #expect(value == nil, sourceLocation: sourceLocation) }
func expectGreaterThan(_ lhs: Int, _ rhs: Int, _ message: String, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(lhs > rhs, Comment(rawValue: message), sourceLocation: sourceLocation)
}
func requireValue<T>(_ value: T?, sourceLocation: SourceLocation = #_sourceLocation) throws -> T { try #require(value, sourceLocation: sourceLocation) }
func recordFailure(_ message: String, sourceLocation: SourceLocation = #_sourceLocation) { Issue.record(Comment(rawValue: message), sourceLocation: sourceLocation) }
