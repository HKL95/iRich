// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "IRichCore",
    platforms: [.iOS("26.0"), .macOS("26.0"), .watchOS("26.0")],
    products: [.library(name: "IRichCore", targets: ["IRichCore"])],
    targets: [
        .target(name: "IRichCore"),
        .testTarget(name: "IRichCoreTests", dependencies: ["IRichCore"]),
    ]
)
