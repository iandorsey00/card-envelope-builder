// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CardEnvelopeBuilder",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "card-envelope-builder", targets: ["CardEnvelopeBuilder"])],
    dependencies: [.package(path: "../et8550-printing")],
    targets: [
        .target(name: "BuilderCore", dependencies: [.product(name: "ET8550Printing", package: "et8550-printing")]),
        .executableTarget(name: "CardEnvelopeBuilder", dependencies: ["BuilderCore"]),
        .testTarget(name: "BuilderCoreTests", dependencies: ["BuilderCore", "CardEnvelopeBuilder"])
    ]
)
