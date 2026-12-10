// swift-tools-version: 6.0
import PackageDescription

// Swift Package Manager support for React Native's SwiftPM autolinking (React Native 0.88 and later).
// CocoaPods apps use braze-react-native-sdk.podspec, which compiles the same sources.
//
// The Swift and Objective-C sources live in one folder because the podspec builds them as one module.
// SwiftPM cannot build one target from both languages, so they are split into two targets.
// The Objective-C target does not depend on the Swift target. It reaches the Swift classes
// through the declarations in BrazeReactSwiftInterface.h, and the linker resolves them.
//
// React Native's autolinker finds the two React packages relative to
// build/generated/autolinking/libs/braze_react_native_sdk in the app.

// The Braze Swift SDK version. The podspec reads this line, so update it here only.
let brazeSwiftSDKVersion = "20.0.0"

let sourcesPath = "iOS/BrazeReactBridge/BrazeReactBridge"

let package = Package(
  name: "braze_react_native_sdk",
  platforms: [.iOS("15.1")],
  products: [
    .library(
      name: "braze_react_native_sdk",
      targets: ["braze_react_native_sdk", "BrazeReactBridgeObjC"]
    )
  ],
  dependencies: [
    .package(url: "https://github.com/braze-inc/braze-swift-sdk", .upToNextMinor(from: Version(stringLiteral: brazeSwiftSDKVersion))),
    .package(name: "ReactNative", path: "../../../../xcframeworks"),
    .package(name: "React-GeneratedCode", path: "../../../ios"),
  ],
  targets: [
    .target(
      name: "BrazeReactBridgeObjC",
      dependencies: [
        .product(name: "BrazeKit", package: "braze-swift-sdk"),
        .product(name: "BrazeUI", package: "braze-swift-sdk"),
        .product(name: "BrazeLocation", package: "braze-swift-sdk"),
        .product(name: "ReactHeaders", package: "ReactNative"),
        .product(name: "ReactNativeHeaders", package: "ReactNative"),
        .product(name: "ReactNativeDependenciesHeaders", package: "ReactNative"),
        .product(name: "ReactAppHeaders", package: "React-GeneratedCode"),
      ],
      path: sourcesPath,
      sources: [
        "BrazeBannerUIHelper.m",
        "BrazeBannerView.mm",
        "BrazeReactBridge.mm",
        "BrazeReactDataTranslator.m",
        "BrazeReactUtils.m",
        "BrazeUIHandler.m",
      ],
      publicHeadersPath: "include",
      cxxSettings: [
        .define("DEBUG", .when(configuration: .debug)),
        .define("NDEBUG", .when(configuration: .release)),
      ],
      linkerSettings: [
        .linkedFramework("UIKit"),
        .linkedFramework("Foundation"),
        .linkedFramework("UserNotifications"),
      ]
    ),
    .target(
      name: "braze_react_native_sdk",
      dependencies: [
        "BrazeReactBridgeObjC",
        .product(name: "BrazeKit", package: "braze-swift-sdk"),
        .product(name: "BrazeUI", package: "braze-swift-sdk"),
      ],
      path: sourcesPath,
      sources: [
        "BrazePushLogoutMapping.swift",
        "BrazeReactEvents.swift",
        "BrazeReactInitializer.swift",
        "EventSubscriptionHandler.swift",
      ],
      swiftSettings: [.swiftLanguageMode(.v5)]
    ),
  ],
  cxxLanguageStandard: .cxx20
)
