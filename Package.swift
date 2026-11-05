// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Mica",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MicaCore", targets: ["MicaCore"]),
        .executable(name: "Mica", targets: ["Mica"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "MicaCore", dependencies: ["CSQLite"]),
        .executableTarget(name: "Mica", dependencies: ["MicaCore"],
                          linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("Carbon"), .linkedFramework("Vision"), .linkedFramework("ServiceManagement")]),
        .testTarget(name: "MicaCoreTests", dependencies: ["MicaCore"]),
        .testTarget(name: "MicaSystemTests", dependencies: ["Mica", "MicaCore"])
    ]
)
