import Foundation
import PlanetCore

/// Known stars that carry a PlanetKit 0.23–0.28 object, matched on catalog aliases like `StarFeatures.variables`.
/// The objects are PlanetKit's presets (sources in PlanetKit), so the close-up shows the published shapes.
enum KnownObjects {
    struct Objects {
        var neutronStar: NeutronStarSystem?
        var closeBinary: CloseBinary?
        var nebula: PlanetCore.Nebula?
        var starWind: StarWind?
        var disk: ProtoplanetaryDisk?
    }

    private static func entries() -> [([String], Objects)] {
        [
            // Massive stars and their winds (#112).
            (["V* alf Ori", "* alf Ori", "Betelgeuse"], Objects(starWind: .betelgeuse)),
            (["V* alf Sco", "* alf Sco", "Antares"], Objects(starWind: .antares)),
            (["* bet Ori", "Rigel"], Objects(starWind: .rigel)),
            (["WR 124", "V* QR Sge", "exotic:wr-124"], Objects(nebula: .m167, starWind: .wr124)),
            (["WR 104", "V* V5097 Sgr", "exotic:wr-104"], Objects(starWind: .wr104)),
            (["V* eta Car", "* eta Car", "Eta Carinae", "exotic:eta-car"], Objects(nebula: .homunculus, starWind: .etaCarinae)),
            // Close binaries on Roche equipotentials (#113).
            (["V* bet Per", "* bet Per", "Algol", "Beta Persei"], Objects(closeBinary: .algolRoche)),
            (["* alf Vir", "Spica"], Objects(closeBinary: .spica)),
            (["V* bet Lyr", "* bet Lyr", "Sheliak"], Objects(closeBinary: .betaLyrae)),
            (["V* W UMa", "exotic:w-uma"], Objects(closeBinary: .wUMa)),
            (["V* AW UMa"], Objects(closeBinary: .awUMa)),
            // Young stars with planet-forming disks (#114).
            (["V* HL Tau", "HL Tauri", "exotic:hl-tau"], Objects(disk: .hlTauri)),
            (["V* TW Hya", "TW Hydrae", "exotic:tw-hya"], Objects(disk: .twHydrae)),
            // Neutron stars (#75), with their remnants where PlanetKit has one (#111).
            (["PSR B0833-45", "Vela Pulsar", "exotic:vela-pulsar"], Objects(neutronStar: .vela)),
            (["PSR B0531+21", "Crab Pulsar", "exotic:crab-pulsar"], Objects(neutronStar: .crab, nebula: .crab)),
            (["SGR 1806-20", "exotic:sgr-1806-20"], Objects(neutronStar: .magnetar)),
            (["PSR J0437-4715", "exotic:psr-j0437"], Objects(neutronStar: .millisecondBinary)),
            (["PSR B1257+12", "exotic:psr-b1257"], Objects(neutronStar: .b1257)),
            // Central stars of planetary nebulae (#73).
            (["NGC 7293 central star", "exotic:helix-cs"], Objects(nebula: .helix)),
            (["NGC 6720 central star", "exotic:ring-cs"], Objects(nebula: .ring)),
            (["NGC 6543 central star", "exotic:cats-eye-cs"], Objects(nebula: .catsEye)),
            (["NGC 6302 central star", "exotic:butterfly-cs"], Objects(nebula: .butterfly)),
            (["Cas A central object", "exotic:cas-a-cco"], Objects(nebula: .casA)),
        ]
    }

    static let table: [String: Objects] = {
        var map: [String: Objects] = [:]
        for (names, objects) in entries() { for name in names { map[name] = objects } }
        return map
    }()

    static func objects(aliases: [String]) -> Objects? {
        aliases.lazy.compactMap { table[$0] }.first
    }

    /// PlanetKit's whole system for stars whose planets PlanetKit knows (the pulsar planets of PSR B1257+12).
    static func kitSystem(aliases: [String]) -> PlanetCore.PlanetSystem? {
        aliases.contains { $0 == "PSR B1257+12" || $0 == "exotic:psr-b1257" } ? .psrB1257 : nil
    }
}

extension StarSystem {
    /// Adds the known objects for these names; objects from a `.planetsystem` file are kept.
    mutating func applyKnownObjects(aliases: [String]) {
        if id == "sol" || star.catalogId == "sun" {
            if comets.isEmpty { comets = [.halley, .haleBopp, .sungrazer] }
            return
        }
        guard let known = KnownObjects.objects(aliases: aliases) else { return }
        neutronStar = neutronStar ?? known.neutronStar
        closeBinary = closeBinary ?? known.closeBinary
        nebulaShell = nebulaShell ?? known.nebula
        starWind = starWind ?? known.starWind
        protoplanetaryDisk = protoplanetaryDisk ?? known.disk
    }
}

extension StarSystem {
    /// This system moved onto a catalog star: its id, name, render index and position (planets and objects kept).
    func placed(id: String, name: String, renderIndex: Int, catalogId: String, positionLy: SIMD3<Double>) -> StarSystem {
        let s = star
        var copy = StarSystem(id: id, name: name, star: Star(name: name, renderIndex: renderIndex, catalogId: catalogId,
                                                              spectralClass: s.spectralClass, teffK: s.teffK, radiusSolar: s.radiusSolar,
                                                              luminositySolar: s.luminositySolar, color: s.color,
                                                              positionLy: [positionLy.x, positionLy.y, positionLy.z],
                                                              massSolar: s.massSolar),
                              planets: planets)
        copy.generated = generated; copy.forged = forged; copy.knownHostWithoutData = knownHostWithoutData
        copy.variability = variability; copy.belts = belts
        copy.neutronStar = neutronStar; copy.closeBinary = closeBinary; copy.nebulaShell = nebulaShell
        copy.starWind = starWind; copy.protoplanetaryDisk = protoplanetaryDisk; copy.comets = comets
        copy.originLy = positionLy
        copy.source = source
        return copy
    }
}
