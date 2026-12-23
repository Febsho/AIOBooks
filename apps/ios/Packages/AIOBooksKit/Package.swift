// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AIOBooksKit",
    platforms: [.iOS(.v26), .macOS(.v26), .tvOS(.v26)],
    products: [.library(name: "AIOBooksKit", targets: ["AIOBooksKit"])],
    targets: [
        .target(name: "AIOBooksKit"),
        .testTarget(name: "AIOBooksKitTests", dependencies: ["AIOBooksKit"])
    ],
    swiftLanguageModes: [.v6]
)
