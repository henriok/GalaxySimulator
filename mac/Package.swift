// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GalaxyCatalog",
    platforms: [.macOS("27.0")],
    products: [.library(name: "GalaxyCatalog", targets: ["GalaxyCatalog"]),
               .library(name: "SystemForge", targets: ["SystemForge"]),
               .executable(name: "forge-stats", targets: ["ForgeStats"]),
               .executable(name: "catalog-check", targets: ["CatalogCheck"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "GalaxyCatalog", dependencies: ["CSQLite"]),
        .executableTarget(name: "CatalogCheck", dependencies: ["GalaxyCatalog"]),
        .testTarget(name: "GalaxyCatalogTests", dependencies: ["GalaxyCatalog"]),
        // Procedural planet systems with FAB codes; no rendering dependency.
        .target(name: "SystemForge"),
        .executableTarget(name: "ForgeStats", dependencies: ["SystemForge", "CSQLite"]),
        .testTarget(name: "SystemForgeTests", dependencies: ["SystemForge"]),
    ]
)
