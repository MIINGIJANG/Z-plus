// swift-tools-version:5.9
import PackageDescription

// 잠든 시점 판단 로직만 모은 순수 Swift 패키지 (CoreMotion·WatchKit 없음).
// Mac 터미널에서 `swift test` 로 바로 확인할 수 있고, 워치 앱에서는 로컬 패키지로 넣어 쓴다.
let package = Package(
    name: "SleepOnsetCore",
    platforms: [.watchOS(.v10), .iOS(.v17), .macOS(.v13)],
    products: [.library(name: "SleepOnsetCore", targets: ["SleepOnsetCore"])],
    targets: [
        .target(name: "SleepOnsetCore"),
        .testTarget(
            name: "SleepOnsetCoreTests",
            dependencies: ["SleepOnsetCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
