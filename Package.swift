// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AlignmentKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AlignmentKit", targets: ["AlignmentKit"]),
        .executable(name: "AlignmentMCP", targets: ["AlignmentMCP"]),
    ],
    targets: [
        // Models and the sync protocol: Foundation only, so they also build on Linux.
        .target(name: "AlignmentCore"),
        .target(name: "AlignmentKit", dependencies: ["AlignmentCore"]),
        .testTarget(name: "AlignmentKitTests", dependencies: ["AlignmentKit"]),
        // The Hub's database, reports and MCP server, which also run on Linux
        // from a snapshot. See SERVER.md.
        .systemLibrary(name: "CSQLite", path: "Mac/CSQLite", providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "HubCore", dependencies: ["AlignmentCore", .target(name: "CSQLite", condition: .when(platforms: [.linux]))], path: "Mac/HubCore"),
        // macOS only. Built and bundled by scripts/build-mac.sh.
        .target(name: "HubKit", dependencies: ["AlignmentKit", "HubCore"], path: "Mac/HubKit"),
        .executableTarget(name: "AlignmentHub", dependencies: ["HubKit"], path: "Mac/AlignmentHub"),
        .executableTarget(name: "AlignmentMCP", dependencies: ["HubCore"], path: "Mac/AlignmentMCP"),
        .testTarget(name: "HubKitTests", dependencies: ["HubKit"]),
    ]
)
