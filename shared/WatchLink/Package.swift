// swift-tools-version: 6.0
import PackageDescription

// What the Mac app and the iPhone app have in common: the models, the messages
// between them, and the secure connection those travel over.
let package = Package(
    name: "WatchLink",
    platforms: [.macOS(.v14), .iOS(.v18)],
    products: [.library(name: "WatchLink", targets: ["WatchLink"])],
    targets: [
        .target(name: "WatchLink"),
        .testTarget(name: "WatchLinkTests", dependencies: ["WatchLink"]),
    ]
)
