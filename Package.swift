// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KindleLife",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .target(
            name: "KindleLifeCore",
            path: "Sources/KindleLifeCore"
        ),
        .executableTarget(
            name: "KindleLife",
            dependencies: ["KindleLifeCore"],
            path: "Sources/KindleLife"
        ),
        // XCTestはCLT環境に無いため、素の実行ターゲットで自己検証する（swift run KindleLifeSelfTest）
        .executableTarget(
            name: "KindleLifeSelfTest",
            dependencies: ["KindleLifeCore"],
            path: "Sources/KindleLifeSelfTest"
        )
    ]
)
