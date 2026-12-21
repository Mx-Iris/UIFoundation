// swift-tools-version: 6.2
import PackageDescription
import CompilerPluginSupport
import Foundation

extension Package.Dependency {
    enum LocalSearchPath {
        case package(path: String, isRelative: Bool, isEnabled: Bool)
    }

    static func package(local localSearchPaths: LocalSearchPath..., remote: Package.Dependency) -> Package.Dependency {
        let currentFilePath = #filePath
        let isClonedDependency = currentFilePath.contains("/checkouts/") ||
            currentFilePath.contains("/SourcePackages/") ||
            currentFilePath.contains("/.build/")

        if isClonedDependency {
            return remote
        }
        for local in localSearchPaths {
            switch local {
            case .package(let path, let isRelative, let isEnabled):
                guard isEnabled else { continue }
                let url = if isRelative, let resolvedURL = URL(string: path, relativeTo: URL(fileURLWithPath: #filePath)) {
                    resolvedURL
                } else {
                    URL(fileURLWithPath: path)
                }

                if FileManager.default.fileExists(atPath: url.path) {
                    return .package(path: url.path)
                }
            }
        }
        return remote
    }
}

let appkitPlatforms: [Platform] = [.macOS]

let uikitPlatforms: [Platform] = [.iOS, .tvOS, .visionOS, .watchOS, .macCatalyst]

let swiftSettings: [SwiftSetting] = [
//    .internalImportsByDefault
]

let package = Package(
    name: "UIFoundation",
    defaultLocalization: "en",
    platforms: [
        // AppKit -- macOS 14 is AppKitPlus's own floor from the release after 0.23.0:
        // below macOS 13.3, Swift emits the records of its renamed protocols under
        // their source names, and casts to them or conformances of them silently fail
        // (swiftlang/swift#94329). A binary target's platform requirement is checked
        // on the package graph against this package's own floor, not the app's, so
        // neither `@available` nor `#if AppKitPlus` can keep this lower while the
        // trait is available. Raised ahead of that release, which is safe: a floor
        // above a dependency's is fine. See the Evolution proposals
        // `appkitplus-layer-backed-view` and `raise-deployment-target-to-macos-14`.
        .macOS(.v14),
        // UIKit
        .iOS(.v13), .macCatalyst(.v13), .tvOS(.v13), .visionOS(.v1), .watchOS(.v6),
    ],
    products: [
        .library(
            name: "UIFoundation",
            targets: [
                "UIFoundation",
            ],
        ),

        .library(
            name: "UIFoundationToolbox",
            targets: [
                "UIFoundationToolbox",
            ],
        ),

        .library(
            name: "UIFoundationSettings",
            targets: [
                "UIFoundationSettings",
            ],
        ),

        .library(
            name: "UIFoundationSettingsUI",
            targets: [
                "UIFoundationSettingsUI",
            ],
        ),

        // Deliberately not reachable through the `UIFoundation` umbrella: its top-level
        // names (`Component`, `Spacer`) collide with ones the umbrella already exports,
        // and a separate product means consumers that never depend on it never compile
        // it. That product boundary is also why this one carries no trait --
        // see Documentations/Evolutions/0024-component-layout-system.md.
        .library(
            name: "UIFoundationComponent",
            targets: [
                "UIFoundationComponent",
            ],
        ),

        // The data layer for tables of millions of rows: a row source that fetches any
        // range on demand, a cache that keeps only the windows around the visible rows, a
        // background row search, and a controller that runs them for one table. A product
        // of its own so that a renderer-agnostic module can depend on it without compiling
        // or linking AppKit -- which only holds while its target depends on no other
        // target here. `UIFoundationAppKit` builds `WindowedTable` on it and re-exports it.
        // See Documentations/WindowedRows.md.
        .library(
            name: "UIFoundationWindowedRows",
            targets: [
                "UIFoundationWindowedRows",
            ],
        ),
    ],
    traits: [
        .trait(name: "AppKitPlus"),
        .trait(name: "AppleInternal"),
        .trait(name: "FilterUI"),
        .trait(name: "IDEIcons"),
        .trait(name: "Navigation"),
        .trait(name: "NSAttributedStringBuilder"),
        .trait(name: "QuickActionBar"),
        .trait(name: "Settings"),
        // Reaches for `NSWindow._setContentBlurRadius:` (hence AppleInternal) and hosts its
        // sub-pages in this library's own navigation stack (hence Navigation). Enabling those
        // two by hand is not something a consumer should have to remember.
        .trait(name: "SpotlightPanel", enabledTraits: ["AppleInternal", "Navigation"]),
        .trait(name: "StatusItemController"),
        .trait(name: "SystemHUD"),
        .trait(name: "TabBar"),
        .trait(name: "WelcomePanel"),
    ],
    dependencies: [
        .package(
            // 0.24.0 gave `NSLayerBackedView` its own appearance members, which take over
            // `LayerBackedView`'s under the `AppKitPlus` trait; that code path is written against
            // them. An older release would leave the pipeline both ways. See the Evolution proposal
            // `appkitplus-owns-layer-backed-view-appearance` and Documentations/AppKitPlus.md.
            url: "https://github.com/AppKitSupportProgram/AppKitPlus-Release",
            from: "0.24.0",
        ),
        .package(
            // Set USING_LOCAL_DEPENDENCIES=1 to build against a sibling FrameworkToolbox
            // checkout, for a change that spans both repositories.
            local: .package(
                path: "../FrameworkToolbox",
                isRelative: true,
                isEnabled: Context.environment["USING_LOCAL_DEPENDENCIES"] == "1",
            ),
            remote: .package(
                url: "https://github.com/Mx-Iris/FrameworkToolbox",
                from: "0.19.0",
            ),
        ),
        .package(
            url: "https://github.com/p-x9/AssociatedObject",
            from: "0.13.0",
        ),
        .package(
            // For `UIFoundationSettingsMacros`. The same range as FrameworkToolbox's, so the
            // graph keeps resolving to one swift-syntax version.
            url: "https://github.com/swiftlang/swift-syntax.git",
            "600.0.0" ..< "604.0.0",
        ),
    ],
    targets: [
        .target(
            name: "UIFoundationTypealias",
        ),

        .target(
            name: "UIFoundation",
            dependencies: [
                .target(name: "UIFoundationAppKit", condition: .when(platforms: appkitPlatforms)),
                .target(name: "UIFoundationUIKit", condition: .when(platforms: uikitPlatforms)),
                "UIFoundationUtilities",
                "UIFoundationToolbox",
                "UIFoundationTypealias",
                "UIFoundationShared",
                .target(name: "UIFoundationAppleInternal", condition: .when(traits: ["AppleInternal"])),
                .target(name: "UIFoundationAppleInternalObjC", condition: .when(traits: ["AppleInternal"])),
            ],
            swiftSettings: swiftSettings,
        ),

        .target(
            name: "UIFoundationAppKit",
            dependencies: [
                "UIFoundationToolbox",
                "UIFoundationTypealias",
                "UIFoundationUtilities",
                "UIFoundationShared",
                .product(name: "AssociatedObject", package: "AssociatedObject"),
                .product(name: "OSToolbox", package: "FrameworkToolbox"),
                "UIFoundationWindowedRows",
                .product(name: "AppKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: appkitPlatforms, traits: ["AppKitPlus"])),
                .target(name: "UIFoundationAppleInternalObjC", condition: .when(platforms: appkitPlatforms, traits: ["AppleInternal"])),
            ],
            resources: [
                .process("Resources"),
                .process("Filter/Resources/Colors.xcassets"),
                .process("Filter/Resources/Symbols.xcassets"),
                .process("Filter/Resources/MoreSymbols.xcassets"),
                .process("Filter/Resources/Localization"),
                .process("Filter/Resources/Documentation.docc"),
            ],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "UIFoundationUIKit",
            dependencies: [
                "UIFoundationToolbox",
                "UIFoundationTypealias",
                "UIFoundationUtilities",
                "UIFoundationShared",
            ],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "UIFoundationShared",
            dependencies: [
                "UIFoundationToolbox",
                "UIFoundationTypealias",
            ],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "UIFoundationUtilities",
            dependencies: [
                "UIFoundationToolbox",
                "UIFoundationTypealias",
            ],
            swiftSettings: swiftSettings,
        ),
        .target(
            name: "UIFoundationToolbox",
            dependencies: [
                "UIFoundationTypealias",
                .product(name: "FrameworkToolbox", package: "FrameworkToolbox"),
                .product(name: "FoundationToolbox", package: "FrameworkToolbox"),
                .product(name: "AssociatedObject", package: "AssociatedObject"),
                .product(name: "AppKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: appkitPlatforms, traits: ["AppKitPlus"])),
            ],
            swiftSettings: swiftSettings,
        ),

        .target(
            name: "UIFoundationAppleInternal",
            dependencies: [
                "UIFoundationAppleInternalObjC",
                "UIFoundationAppKit",
                "UIFoundationCarbonInternal",
                .product(name: "ObjCRuntimeToolbox", package: "FrameworkToolbox"),
                .product(name: "OSToolbox", package: "FrameworkToolbox"),
                .product(name: "AppKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: appkitPlatforms, traits: ["AppKitPlus"])),
            ],
            swiftSettings: swiftSettings,
        ),

        .target(
            name: "UIFoundationCarbonInternal",
        ),

        .target(
            name: "UIFoundationAppleInternalObjC",
        ),

        .target(
            name: "UIFoundationSettings",
            dependencies: [
                "UIFoundationSettingsMacros",
                // The logging macros, for the store's reference-type branch report.
                .product(name: "OSToolbox", package: "FrameworkToolbox"),
            ],
            swiftSettings: swiftSettings,
        ),

        // Implements `@SettingsModel` and `@PersistenceIgnored`, declared in
        // `UIFoundationSettings`. See Documentations/SettingsWindow.md.
        .macro(
            name: "UIFoundationSettingsMacros",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
                .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            ],
            swiftSettings: swiftSettings,
        ),

        .target(
            name: "UIFoundationSettingsUI",
            dependencies: [
                "UIFoundationSettings",
                .target(name: "UIFoundationAppKit", condition: .when(platforms: appkitPlatforms)),
                // The logging macros, for the search index's duplicate-identifier report.
                .product(name: "OSToolbox", package: "FrameworkToolbox"),
            ],
            // The module ships user-facing text of its own (the back / forward
            // buttons), so it needs a bundle to look strings up in. Without a
            // resource here `#bundle` does not resolve, and a plain literal
            // would silently search the app's catalog instead of this one.
            resources: [
                .process("Resources"),
            ],
            swiftSettings: swiftSettings,
        ),

        // Declarative layout system ported from lkzhao/UIComponent. Computes frames
        // itself instead of going through Auto Layout, and pairs that with view reuse
        // and visible-frame culling -- the combination `HStackView` / `VStackView`
        // cannot offer. Depends on neither `UIFoundationShared` nor the umbrella, so
        // `Component` and `Spacer` keep their upstream names.
        .target(
            name: "UIFoundationComponent",
            dependencies: [
                "UIFoundationTypealias",
                "UIFoundationToolbox",
                .product(name: "AssociatedObject", package: "AssociatedObject"),
            ],
            swiftSettings: swiftSettings,
        ),

        // Must not depend on any other target in this package, so that depending on
        // it never brings in AppKit or UIKit -- see the product's comment above.
        // `OSToolbox` is only for the logging and signpost macros.
        .target(
            name: "UIFoundationWindowedRows",
            dependencies: [
                .product(name: "OSToolbox", package: "FrameworkToolbox"),
            ],
            swiftSettings: swiftSettings,
        ),

        .testTarget(
            name: "UIFoundationTests",
            dependencies: [
                "UIFoundation",
                "UIFoundationToolbox",
                "UIFoundationSettings",
                // Named directly because it is deliberately outside the umbrella;
                // only the files that import it see `Component` / `Spacer`.
                "UIFoundationComponent",
                .target(name: "UIFoundationSettingsUI", condition: .when(platforms: appkitPlatforms)),
                // Named directly, on top of reaching it through the umbrella, so `@testable`
                // can see the internal pieces of SpotlightPanel's animation layer.
                .target(
                    name: "UIFoundationAppleInternal",
                    condition: .when(platforms: appkitPlatforms, traits: ["AppleInternal"])
                ),
                // `Mutex`, for the test doubles that several threads write to.
                .product(name: "OSToolbox", package: "FrameworkToolbox"),
                .product(name: "AppKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: appkitPlatforms, traits: ["AppKitPlus"])),
            ],
        ),

        // A test target of its own, so these tests build without the AppKit layers.
        .testTarget(
            name: "UIFoundationWindowedRowsTests",
            dependencies: [
                "UIFoundationWindowedRows",
            ],
        ),

        // Expansion tests for `@SettingsModel`, through swift-syntax's own generic test
        // support with failures sent to Swift Testing -- no third-party assertion library.
        .testTarget(
            name: "UIFoundationSettingsMacrosTests",
            dependencies: [
                "UIFoundationSettingsMacros",
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
            ],
        ),
    ],
    swiftLanguageModes: [.v5],
)

extension SwiftSetting {
    static let existentialAny: Self = .enableUpcomingFeature("ExistentialAny") // SE-0335, Swift 5.6,  SwiftPM 5.8+
    static let internalImportsByDefault: Self = .enableUpcomingFeature("InternalImportsByDefault") // SE-0409, Swift 6.0,  SwiftPM 6.0+
    static let memberImportVisibility: Self = .enableUpcomingFeature("MemberImportVisibility") // SE-0444, Swift 6.1,  SwiftPM 6.1+
    static let inferIsolatedConformances: Self = .enableUpcomingFeature("InferIsolatedConformances") // SE-0470, Swift 6.2,  SwiftPM 6.2+
    static let nonisolatedNonsendingByDefault: Self = .enableUpcomingFeature("NonisolatedNonsendingByDefault") // SE-0461, Swift 6.2,  SwiftPM 6.2+
    static let immutableWeakCaptures: Self = .enableUpcomingFeature("ImmutableWeakCaptures") // SE-0481, Swift 6.2,  SwiftPM 6.2+
}
