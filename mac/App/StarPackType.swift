import UniformTypeIdentifiers

extension UTType {
    /// Galaxy Simulator star catalogue pack (.gspack), declared in Info.plist (UTExportedTypeDeclarations).
    static let galaxyStarPack = UTType(exportedAs: "se.wannheden.galaxysimulator.starpack", conformingTo: .database)
}
