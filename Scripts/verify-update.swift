import Foundation
import CryptoKit

// Public-key-only verification: checking a release never needs Keychain access.
final class Enclosures: NSObject, XMLParserDelegate {
    var values: [[String: String]] = []
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        if elementName == "enclosure" { values.append(attributeDict) }
    }
}
func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw NSError(domain: "ProCue.ReleaseVerification", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}
do {
    try require(CommandLine.arguments.count > 1, "Usage: swift Scripts/verify-update.swift appcast.xml [Info.plist]")
    let feedURL = URL(fileURLWithPath: CommandLine.arguments[1])
    let plistURL = URL(fileURLWithPath: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "Resources/Info.plist")
    let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plistURL), format: nil) as! [String: Any]
    let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: info["SUPublicEDKey"] as! String)!)
    let feed = try Data(contentsOf: feedURL)
    let marker = Data("<!-- sparkle-signatures:".utf8)
    guard let footerStart = feed.range(of: marker, options: .backwards)?.lowerBound,
          let footer = String(data: feed[footerStart...], encoding: .utf8) else {
        throw NSError(domain: "ProCue.ReleaseVerification", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing feed signature."])
    }
    let signatureLine = footer.components(separatedBy: "\n").first { $0.hasPrefix("edSignature: ") }
    let lengthLine = footer.components(separatedBy: "\n").first { $0.hasPrefix("length: ") }
    let signature = signatureLine.flatMap { Data(base64Encoded: String($0.dropFirst(13))) }
    let length = lengthLine.flatMap { Int($0.dropFirst(8)) }
    try require(length == footerStart, "Signed feed length is inconsistent.")
    try require(signature.map { key.isValidSignature($0, for: feed.prefix(footerStart)) } == true, "Feed signature is invalid.")
    let parser = XMLParser(data: feed.prefix(footerStart)), enclosures = Enclosures()
    parser.delegate = enclosures
    try require(parser.parse() && !enclosures.values.isEmpty, "Feed XML is invalid or contains no updates.")
    for item in enclosures.values {
        guard let urlText = item["url"], let url = URL(string: urlText),
              let encodedSignature = item["sparkle:edSignature"], let sig = Data(base64Encoded: encodedSignature),
              let countText = item["length"], let count = Int(countText) else {
            throw NSError(domain: "ProCue.ReleaseVerification", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid update enclosure."])
        }
        let archive = try Data(contentsOf: feedURL.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent))
        try require(archive.count == count, "Update archive length mismatch.")
        try require(key.isValidSignature(sig, for: archive), "Update archive signature is invalid.")
        print("Verified feed and archive: \(url.lastPathComponent)")
    }
} catch {
    fputs("Release verification failed: \(error.localizedDescription)\n", stderr)
    exit(1)
}
