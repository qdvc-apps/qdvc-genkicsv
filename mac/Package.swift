// swift-tools-version: 5.10
//
// 元気CSV for macOS: a native CSV editor whose files can become 元気CSV data
// sheets, with typed columns, conditional formatting, saved views and SQL
// queries. See ../docs/REQUIREMENTS.md and docs/FILE_FORMAT.md.
//
// Build:   swift build
// Test:    swift test
// Bundle:  scripts/build-app.sh   (ad-hoc signed .app, no Apple account needed)
//
// Swift 5 language mode (tools version 5.10), as in the other QDVC Mac apps.

import PackageDescription

var products: [Product] = [
    .library(name: "GenkiCore", targets: ["GenkiCore"]),
]
var targets: [Target] = [
    // The model: Foundation only (SQLite on macOS), no AppKit or SwiftUI,
    // unit-testable, and builds on Linux (without SQL).
    .target(name: "GenkiCore"),
    .testTarget(name: "GenkiCoreTests", dependencies: ["GenkiCore"]),
]

#if os(macOS)
// The AppKit and SwiftUI app. Declared on macOS only, so the core and its
// tests also build with a Linux Swift toolchain.
products.insert(.executable(name: "GenkiCSV", targets: ["GenkiCSV"]), at: 0)
targets.insert(.executableTarget(name: "GenkiCSV", dependencies: ["GenkiCore"]), at: 1)
#endif

let package = Package(
    name: "GenkiCSV",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
