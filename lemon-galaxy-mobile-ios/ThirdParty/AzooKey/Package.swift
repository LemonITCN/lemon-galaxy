// swift-tools-version: 6.1
// 由 scripts/vendor-azookey.sh 生成，不要手改。
// azooKey 假名汉字转换（AzooKeyKanaKanjiConverter v0.11.2，MIT）的精简本地包：不带 Zenzai、表情词典；
// 依赖的 swift-algorithms / swift-numerics / swift-collections 只取用到的模块（Apache-2.0），许可证见 LICENSES/。
import PackageDescription

let azooKeySettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]
let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "AzooKey",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "AzooKeyDictionary", targets: ["AzooKeyDictionary"]),
    ],
    targets: [
        .target(name: "_NumericsShims", path: "Sources/_NumericsShims"),
        .target(name: "RealModule", dependencies: ["_NumericsShims"], path: "Sources/RealModule", swiftSettings: swift5),
        .target(name: "Algorithms", dependencies: ["RealModule"], path: "Sources/Algorithms", swiftSettings: swift5),
        .target(name: "InternalCollectionsUtilities", path: "Sources/InternalCollectionsUtilities", swiftSettings: swift5),
        .target(name: "OrderedCollections", dependencies: ["InternalCollectionsUtilities"], path: "Sources/OrderedCollections", swiftSettings: swift5),
        .target(name: "HeapModule", dependencies: ["InternalCollectionsUtilities"], path: "Sources/HeapModule", swiftSettings: swift5),
        .target(name: "SwiftUtils", dependencies: ["Algorithms"], path: "Sources/SwiftUtils", swiftSettings: azooKeySettings),
        .target(name: "EfficientNGram", path: "Sources/EfficientNGram", swiftSettings: azooKeySettings),
        .target(
            name: "KanaKanjiConverterModule",
            dependencies: ["SwiftUtils", "EfficientNGram", "OrderedCollections", "HeapModule", "Algorithms"],
            path: "Sources/KanaKanjiConverterModule",
            swiftSettings: azooKeySettings
        ),
        .target(
            name: "AzooKeyDictionary",
            dependencies: ["KanaKanjiConverterModule"],
            path: "Sources/AzooKeyDictionary",
            resources: [.copy("Dictionary")],
            swiftSettings: azooKeySettings
        ),
    ]
)
