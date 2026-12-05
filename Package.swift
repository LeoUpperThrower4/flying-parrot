// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FlyingParrot",
    platforms: [.macOS("13.3")],
    products: [
        .executable(name: "FlyingParrotApp", targets: ["FlyingParrotApp"]),
        .executable(name: "ParrotInput", targets: ["ParrotInput"]),
        .library(name: "FlyingParrotCore", targets: ["FlyingParrotCore"]),
        .library(name: "FlyingParrotRuntime", targets: ["FlyingParrotRuntime"])
    ],
    targets: [
        .target(name: "FlyingParrotCore"),
        .target(name: "ParrotComposition"),
        .executableTarget(name: "ParrotInput", dependencies: ["ParrotComposition"]),
        .executableTarget(name: "FlyingParrotApp", dependencies: ["FlyingParrotRuntime", "FlyingParrotCore", "ParrotComposition"]),
        .testTarget(name: "FlyingParrotAppTests", dependencies: ["FlyingParrotApp", "ParrotComposition"]),
        .binaryTarget(name: "whisper", path: "Vendor/whisper.xcframework"),
        .target(name: "FlyingParrotRuntime", dependencies: ["FlyingParrotCore", "whisper"],
                resources: [.copy("Notices")]),
        .testTarget(name: "FlyingParrotRuntimeTests", dependencies: ["FlyingParrotRuntime"]),
        .testTarget(name: "FlyingParrotCoreTests", dependencies: ["FlyingParrotCore"])
    ]
)
