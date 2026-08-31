// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MecsolPDF",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MecsolPDF", targets: ["MecsolPDF"])
    ],
    targets: [
        .executableTarget(
            name: "MecsolPDF",
            path: "Sources/MecsolPDF"
        )
    ]
)
