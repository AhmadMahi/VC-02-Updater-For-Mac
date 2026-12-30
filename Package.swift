// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "VC02Updater",
    platforms: [.macOS(.v13)],
    targets: [
        // Serial port, firmware checks and transfer protocol. No UI code.
        .target(name: "UpdaterCore"),
        // The Mac app.
        .executableTarget(name: "VC02Updater", dependencies: ["UpdaterCore"]),
        // Flashes a simulated board. Run with: swift run SelfTest <file.bin>
        .executableTarget(name: "SelfTest", dependencies: ["UpdaterCore"]),
    ]
)
