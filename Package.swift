// swift-tools-version:5.10
import PackageDescription

// 外部ライブラリは使わない方針（中身をすべて自分で読めるようにするため）。
let package = Package(
    name: "BrowserRouter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "BrowserRouter", targets: ["BrowserRouter"]),
    ],
    targets: [
        // 画面を持たない中核部分（設定の読み込み・振り分け・起動のしかたの計算）。単体テストの対象。
        .target(
            name: "RouterCore",
            linkerSettings: [.linkedFramework("JavaScriptCore")]
        ),
        // メニューバーアプリ本体（AppKit / SwiftUI）。
        .executableTarget(
            name: "BrowserRouter",
            dependencies: ["RouterCore"],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "RouterCoreTests",
            dependencies: ["RouterCore"]
        ),
    ]
)
