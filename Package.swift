// swift-tools-version:5.9
//
// 岛仔 macOS 版：SwiftUI 界面 + Rust 逻辑核心（core/）。
//
// Rust 核心是可选链接的：
// - `make core` 先编出 core/target/release/libdaozai_core.a；
// - 用 `DAOZAI_RUST=1 swift build` 构建时链接它，并定义编译条件 DAOZAI_RUST；
// - 没有 Rust 工具链时直接 `swift build`，界面照常运行，农历等改用 Swift 备用实现。
// 用环境变量而不是只看文件是否存在：SwiftPM 会缓存清单结果，环境变量变化才会可靠地触发重新解析。

import PackageDescription
import Foundation

let packageRoot = Context.packageDirectory
let rustLibDir = packageRoot + "/core/target/release"
let wantsRust = Context.environment["DAOZAI_RUST"] == "1"
let hasRustLib = FileManager.default.fileExists(atPath: rustLibDir + "/libdaozai_core.a")
let useRust = wantsRust && hasRustLib

var extraTargets: [Target] = []
var appDependencies: [Target.Dependency] = []
var appSwiftSettings: [SwiftSetting] = []

if useRust {
    extraTargets.append(
        .target(
            name: "DaozaiCoreFFI",
            path: "Sources/DaozaiCoreFFI",
            linkerSettings: [
                .unsafeFlags(["-L", rustLibDir]),
                .linkedLibrary("daozai_core"),
            ]
        )
    )
    appDependencies.append("DaozaiCoreFFI")
    appSwiftSettings.append(.define("DAOZAI_RUST"))
}

let package = Package(
    name: "Daozai",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Daozai", targets: ["Daozai"]),
    ],
    targets: extraTargets + [
        .executableTarget(
            name: "Daozai",
            dependencies: appDependencies,
            path: "Sources/Daozai",
            resources: [
                // 岛仔表情序列图（assets/pet/expressions，MIT 许可随上游代码一起沿用）。
                .copy("Assets/PetExpressions"),
            ],
            swiftSettings: appSwiftSettings,
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("EventKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("IOKit"),
                .linkedFramework("Security"),
                .linkedFramework("Network"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Carbon"),
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("Vision"),
                .linkedFramework("PDFKit"),
                .linkedFramework("ImageIO"),
                .linkedLibrary("sqlite3"),
                // 把 Info.plist 嵌进可执行文件：直接 `swift run` 时也有 LSUIElement 和自动化权限说明。
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", packageRoot + "/Support/Info.plist",
                ]),
            ]
        ),
    ]
)
