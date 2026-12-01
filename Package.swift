// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SentenceCoach",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SentenceCoachCore", targets: ["SentenceCoachCore"]),
        .executable(name: "SentenceCoach", targets: ["SentenceCoach"])
    ],
    targets: [
        .target(
            name: "CLlamaBridge",
            path: "Sources/CLlamaBridge",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-O2"])
            ]
        ),
        .target(
            name: "SentenceCoachCore",
            dependencies: ["CLlamaBridge"],
            path: "Sources/SentenceCoachCore",
            exclude: ["Resources/SentenceCoach.png"],
            resources: [.copy("Resources/SentenceCoach.icns")],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ApplicationServices"),
                .unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "FoundationModels"])
            ]
        ),
        .executableTarget(
            name: "SentenceCoach",
            dependencies: ["SentenceCoachCore"],
            path: "Sources/SentenceCoachApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "SentenceCoachTests",
            dependencies: ["SentenceCoachCore"],
            path: "Tests/SentenceCoachTests",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-F", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-F", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
                ])
            ]
        )
    ]
)
