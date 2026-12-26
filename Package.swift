// swift-tools-version: 6.0
import PackageDescription

let toolModules = [
    "VideoTools", "AudioTools", "ImageTools", "PDFTools", "ConvertDocTools",
    "TextTools", "FileTools", "MacSystemTools", "MacUtilityTools", "DevTools",
]
let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Multitool",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "KitCore", swiftSettings: v5),
        .target(name: "AppShell", dependencies: ["KitCore"], swiftSettings: v5),
        .executableTarget(
            name: "Multitool",
            dependencies: ["KitCore", "AppShell"] + toolModules.map { Target.Dependency(stringLiteral: $0) },
            swiftSettings: v5
        ),
        .testTarget(name: "KitCoreTests", dependencies: ["KitCore"], swiftSettings: v5),
        .testTarget(name: "AppShellTests", dependencies: ["AppShell", "KitCore"], swiftSettings: v5),
    ]
    + toolModules.map { .target(name: $0, dependencies: ["KitCore"], swiftSettings: v5) }
    + [.testTarget(name: "AllToolsTests", dependencies: ["KitCore"] + toolModules.map { Target.Dependency(stringLiteral: $0) }, swiftSettings: v5)]
    + toolModules.map { .testTarget(name: $0 + "Tests", dependencies: [.init(stringLiteral: $0), "KitCore"], swiftSettings: v5) }
)
