// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "libltc", products: [.library(name: "LTC", type: .dynamic, targets: ["CLTC"])], targets: [.target(name: "CLTC", path: ".", sources: ["src/ltc.c", "src/decoder.c", "src/encoder.c", "src/timecode.c"], publicHeadersPath: "include", cSettings: [.headerSearchPath("src")])])
