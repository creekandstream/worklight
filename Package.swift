// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "Worklight",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Worklight", targets: ["Worklight"])],
    targets: [
        .systemLibrary(name: "LibProc"),
        .target(name: "WorklightCore"),
        .executableTarget(name: "Worklight", dependencies: ["WorklightCore", "LibProc"]),
        .testTarget(name: "WorklightCoreTests", dependencies: ["WorklightCore", "Worklight"])
    ]
)
