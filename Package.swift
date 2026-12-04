// swift-tools-version: 5.9
// The app is built from Pistachio.xcodeproj. This package only exists so the
// platform-independent core (models, sync merge, balances, statement parsing) can be
// unit tested with `swift test` on macOS or Linux, without a simulator.
import PackageDescription

let package = Package(
    name: "PistachioCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PistachioCore", targets: ["PistachioCore"])],
    targets: [
        .target(name: "PistachioCore", path: "Pistachio/Core"),
        .testTarget(name: "PistachioCoreTests", dependencies: ["PistachioCore"], path: "Tests/PistachioCoreTests"),
    ]
)
