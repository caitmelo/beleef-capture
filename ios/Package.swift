// swift-tools-version:5.9
// Tests for the plan maths in BeleefCapture/BeleefCapture/Core.
// The app target compiles the same files. Run on a Mac with:  cd ios && swift test
import PackageDescription

let package = Package(
    name: "FloorPlanCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "FloorPlanCore", targets: ["FloorPlanCore"])],
    targets: [
        .target(name: "FloorPlanCore", path: "BeleefCapture/BeleefCapture/Core"),
        .testTarget(name: "FloorPlanCoreTests", dependencies: ["FloorPlanCore"], path: "Tests/FloorPlanCoreTests"),
    ]
)
