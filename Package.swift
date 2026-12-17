// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ParakeetStudio",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ParakeetStudio", targets: ["ParakeetStudio"]),
        .executable(name: "FluidReference", targets: ["FluidReference"])
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.12.4")
    ],
    targets: [
        .executableTarget(name: "FluidReference", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "ParakeetStudio", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")])
    ]
)
