// swift-tools-version: 6.2
// Paquet de SuperDown : SuperDownCore (analyse du markdown, masquage, curseur, règles d'édition ; sans
// interface, réutilisable sur iPhone) et SuperDownEditor (la zone de texte AppKit + TextKit 2 du Mac).
import PackageDescription

let package = Package(
    name: "SuperDownKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SuperDownCore", targets: ["SuperDownCore"]),
        .library(name: "SuperDownEditor", targets: ["SuperDownEditor"]),
        .library(name: "SuperDownSpace", targets: ["SuperDownSpace"]),
    ],
    dependencies: [
        // Analyseur markdown d'Apple (cmark-gfm), version figée.
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.7.3"),
        // Rendu natif des équations LaTeX (CoreText / CoreGraphics, licence MIT ; polices OFL / GUST), version figée.
        .package(url: "https://github.com/mgriebling/SwiftMath.git", exact: "1.7.3"),
    ],
    targets: [
        .target(name: "SuperDownCore", dependencies: [.product(name: "Markdown", package: "swift-markdown")]),
        .target(name: "SuperDownEditor", dependencies: ["SuperDownCore", .product(name: "SwiftMath", package: "SwiftMath")],
                resources: [.process("Resources")],
                swiftSettings: [.defaultIsolation(MainActor.self)]),
        // Bibliothèque et Spaces : barre latérale, page ouverte, fenêtre d'un Space.
        .target(name: "SuperDownSpace", dependencies: ["SuperDownCore", "SuperDownEditor"], resources: [.process("Resources")],
                swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "SuperDownSpaceTests", dependencies: ["SuperDownSpace", "SuperDownCore", "SuperDownEditor"],
                    swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "SuperDownCoreTests", dependencies: ["SuperDownCore"], resources: [.copy("Corpus")]),
        .testTarget(name: "SuperDownEditorTests", dependencies: ["SuperDownEditor", "SuperDownCore"],
                    swiftSettings: [.defaultIsolation(MainActor.self)]),
    ]
)
