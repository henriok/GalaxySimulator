// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GalaxyCatalog",
    platforms: [.macOS("27.0")],
    products: [.library(name: "GalaxyCatalog", targets: ["GalaxyCatalog"]),
               .executable(name: "forge-stats", targets: ["ForgeStats"]),
               .executable(name: "system-convert", targets: ["SystemConvert"]),
               .executable(name: "catalog-check", targets: ["CatalogCheck"])],
    // PlanetKit owns the render contract and the system forge (PlanetForge), shared with PlanetGen.
    dependencies: [.package(url: "https://github.com/henriok/PlanetKit.git", exact: "1.0.0-rc.2")],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "GalaxyCatalog", dependencies: ["CSQLite"]),
        .executableTarget(name: "CatalogCheck", dependencies: ["GalaxyCatalog"]),
        .testTarget(name: "GalaxyCatalogTests", dependencies: ["GalaxyCatalog"]),
        .executableTarget(name: "ForgeStats", dependencies: [.product(name: "PlanetForge", package: "PlanetKit"), "CSQLite"]),
        // One-shot migration of the retired data/systems/*.json (schema_version 1) to .planetsystem (#34).
        .executableTarget(name: "SystemConvert", dependencies: [.product(name: "PlanetForge", package: "PlanetKit"),
                                                                 .product(name: "PlanetCore", package: "PlanetKit")]),
        // The forge rules, and that this app's inputs follow PlanetKit's render-contract fixtures.
        .testTarget(name: "RenderContractTests", dependencies: [.product(name: "PlanetForge", package: "PlanetKit"),
                                                                 .product(name: "PlanetCore", package: "PlanetKit")]),
    ]
)
