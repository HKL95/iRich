// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "IRichCore",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [.library(name: "IRichCore", targets: ["IRichCore"])],
    targets: [
        .target(name: "IRichCore"),
        .testTarget(name: "IRichCoreTests", dependencies: ["IRichCore"]),
    ]
)
