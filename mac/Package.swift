// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GalaxyCatalog",
    platforms: [.macOS("27.0")],
    products: [.library(name: "GalaxyCatalog", targets: ["GalaxyCatalog"]),
               .executable(name: "catalog-check", targets: ["CatalogCheck"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "GalaxyCatalog", dependencies: ["CSQLite"]),
        .executableTarget(name: "CatalogCheck", dependencies: ["GalaxyCatalog"]),
        .testTarget(name: "GalaxyCatalogTests", dependencies: ["GalaxyCatalog"]),
    ]
)
