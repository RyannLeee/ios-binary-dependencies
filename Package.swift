// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "IOSBinaryDependencies",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "Bugly", targets: ["BuglyWrapper"]),
        .library(name: "WCDBSwift", targets: ["WCDBSwiftWrapper"]),
        .library(name: "WechatOpenSDK", targets: ["WechatOpenSDKWrapper"]),
    ],
    targets: [
        // --- Bugly ---
        .binaryTarget(
            name: "BuglyBinary",
            url: "https://github.com/RyannLeee/ios-binary-dependencies/releases/download/1.0.0/Bugly.xcframework.zip",
            checksum: "8a7458f9bfe78502b117549fb56c164d1e72042b822e241866f181437a9958c0"
        ),
        .target(
            name: "BuglyWrapper",
            dependencies: ["BuglyBinary"],
            path: "Sources/BuglyWrapper",
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                .linkedLibrary("z"),   // libz.tbd   → -lz
                .linkedLibrary("c++"), // libc++.tbd → -lc++
            ]
        ),

        // --- WCDBSwift ---
        .binaryTarget(
            name: "WCDBSwiftBinary",
            url: "https://github.com/RyannLeee/ios-binary-dependencies/releases/download/1.0.0/WCDBSwift.xcframework.zip",
            checksum: "4347e9875d0947aabb39b40bfc7ad14ed6cf06b92f711ea6702cd794783f91a6"
        ),
        .target(
            name: "WCDBSwiftWrapper",
            dependencies: ["WCDBSwiftBinary"],
            path: "Sources/WCDBSwiftWrapper"
            // 按 WCDB 官方文档补充所需系统库（如需要）
        ),

        // --- WechatOpenSDK ---
        .binaryTarget(
            name: "WechatOpenSDKBinary",
            url: "https://github.com/RyannLeee/ios-binary-dependencies/releases/download/1.0.0/WechatOpenSDK.xcframework.zip",
            checksum: "8ae9bcf08216ba167be44953628e1b08a147e1316de5c76399cf461187b085e4"
        ),
        .target(
            name: "WechatOpenSDKWrapper",
            dependencies: ["WechatOpenSDKBinary"],
            path: "Sources/WechatOpenSDKWrapper",
            linkerSettings: [
                .linkedFramework("WebKit"),
                .linkedFramework("Network"),
                .linkedFramework("CoreGraphics"),
            ]
        )
    ]
)