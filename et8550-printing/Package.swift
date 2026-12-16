// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ET8550Printing",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ET8550Printing", targets: ["ET8550Printing"]),
        .executable(name: "et8550-print", targets: ["ET8550CLI"]),
    ],
    targets: [
        .target(name: "ET8550Printing"),
        .executableTarget(name: "ET8550CLI", dependencies: ["ET8550Printing"]),
        .testTarget(name: "ET8550PrintingTests", dependencies: ["ET8550Printing"]),
    ]
)
