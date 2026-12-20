// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DeLinkPDF",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "DeLinkCore", targets: ["DeLinkCore"]),
        .executable(name: "delinkpdf", targets: ["delinkpdf"]),
        .executable(name: "DeLinkPDFApp", targets: ["DeLinkPDFApp"])
    ],
    targets: [
        .target(
            name: "DeLinkCore",
            path: "Sources/DeLinkCore"
        ),
        .executableTarget(
            name: "delinkpdf",
            dependencies: ["DeLinkCore"],
            path: "Sources/delinkpdf"
        ),
        .executableTarget(
            name: "DeLinkPDFApp",
            dependencies: ["DeLinkCore"],
            path: "Sources/DeLinkPDFApp"
        ),
        .testTarget(
            name: "DeLinkCoreTests",
            dependencies: ["DeLinkCore"],
            path: "Tests/DeLinkCoreTests"
        )
    ]
)
