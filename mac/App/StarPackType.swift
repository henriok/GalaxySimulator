import UniformTypeIdentifiers

extension UTType {
    /// Galaxy Simulator star catalogue pack (.gspack), declared in Info.plist (UTExportedTypeDeclarations).
    static let galaxyStarPack = UTType(exportedAs: "se.wannheden.galaxysimulator.starpack", conformingTo: .database)
    /// PlanetKit's star system file (.planetsystem), owned by PlanetGen; imported in Info.plist (UTImportedTypeDeclarations).
    static let planetSystem = UTType(importedAs: "se.wannheden.planetgen.system", conformingTo: .json)
}
