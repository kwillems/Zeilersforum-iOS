// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Alles wat met zeilersforum.nl praat (ophalen, inloggen, uitlezen, versturen), los van de schermen.
// Controleren op de Mac, ook zonder Xcode: `swift run zfcheck` in deze map.
let package = Package(
    name: "ZeilersforumKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ZeilersforumKit", targets: ["ZeilersforumKit"]),
    ],
    dependencies: [
        // Precies de nagekeken versie, zodat zfcheck en de app dezelfde gebruiken (broncodereview iOS).
        .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.14.5"),
    ],
    targets: [
        .target(
            name: "ZeilersforumKit",
            dependencies: ["SwiftSoup"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Controles van de parser (opgeslagen pagina's in Fixtures/) en eventueel van de echte site (--live).
        .executableTarget(
            name: "zfcheck",
            dependencies: ["ZeilersforumKit", "SwiftSoup"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

// Alleen voor scripts/check-app.sh: de schermen van de app als Mac-programma controleren.
if ProcessInfo.processInfo.environment["ZF_APPCHECK"] != nil {
    package.targets.append(.executableTarget(
        name: "AppCheck",
        dependencies: ["ZeilersforumKit"],
        path: "Sources/AppCheck",
        swiftSettings: [.swiftLanguageMode(.v5)]
    ))
}
