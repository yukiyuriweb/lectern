// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Lectern",
    platforms: [.macOS(.v26)],
    targets: [
        // Parsing and text cleanup, kept free of UI so the rules can be tested against the shared fixtures.
        .target(name: "LecternCore", path: "Sources/LecternCore"),
        .executableTarget(
            name: "Lectern",
            dependencies: ["LecternCore"],
            path: "Sources/Lectern",
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "LecternCoreTests", dependencies: ["LecternCore"], path: "Tests/LecternCoreTests"),
    ]
)
