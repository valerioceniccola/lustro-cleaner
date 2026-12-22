// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Lustro",
    defaultLocalization: "it",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "Lustro", targets: ["Lustro"]),
        .executable(name: "lustro-report", targets: ["lustro-report"]),
        .library(name: "LustroCore", targets: ["LustroCore"]),
    ],
    dependencies: [
        // Aggiornamenti dell'app dalle Release di GitHub.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.6"),
    ],
    targets: [
        // Modelli, calcolo delle dimensioni e scanner delle categorie. Solo lettura (M1).
        .target(name: "LustroCore"),
        // App SwiftUI: Panoramica e dettaglio delle categorie.
        .executableTarget(
            name: "Lustro",
            dependencies: ["LustroCore", .product(name: "Sparkle", package: "Sparkle")],
            // In Lustro.app Sparkle sta in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        // Stessa analisi in Terminale, nel formato di tools/mac-report.sh, per confrontare i numeri.
        .executableTarget(name: "lustro-report", dependencies: ["LustroCore"]),
        .testTarget(name: "LustroCoreTests", dependencies: ["LustroCore"]),
    ]
)
