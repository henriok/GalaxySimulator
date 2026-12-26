import Foundation
import PlanetCore

/// Known variable stars and debris disks (PlanetKit 0.12–0.13), matched on catalog aliases (SIMBAD/GCVS names).
/// Periods and amplitudes from GCVS/AAVSO; bolometric amplitudes are smaller than the visual ones.
enum StarFeatures {
    /// Bolometric amplitude, temperature swing and radius swing for each kind, scaled from PlanetKit's presets.
    private static func pulsating(_ kind: StarVariability.Kind, days: Double, mag: Double, swingK: Double, radius: Double,
                                  cycle: Double = 6) -> StarVariability {
        StarVariability(kind: kind, periodDays: days, amplitudeMag: mag, temperatureSwingK: swingK, radiusSwing: radius,
                        displayCycleSeconds: cycle)
    }
    private static func eclipsing(days: Double, mag: Double, primary: Double, secondary: Double, width: Double = 0.08,
                                  companion: Double, companionK: Double, separation: Double, inclination: Double) -> StarVariability {
        var v = StarVariability(kind: .eclipsing, periodDays: days, amplitudeMag: mag, primaryDepth: primary,
                                secondaryDepth: secondary, eclipseWidth: width)
        v.companionRadiusRatio = companion; v.companionTemperatureK = companionK
        v.separationRadii = separation; v.inclinationDeg = inclination
        return v
    }

    /// Alias (as in the catalog, e.g. "V* del Cep") → variability.
    static let variables: [String: StarVariability] = {
        var map: [String: StarVariability] = [
            // Classical Cepheids.
            "V* del Cep": .deltaCephei,
            "V* eta Aql": pulsating(.cepheid, days: 7.177, mag: 0.5, swingK: 1000, radius: 0.12),
            "V* zet Gem": pulsating(.cepheid, days: 10.15, mag: 0.4, swingK: 900, radius: 0.1, cycle: 7),
            "V* l Car": pulsating(.cepheid, days: 35.56, mag: 0.6, swingK: 1100, radius: 0.18, cycle: 9),
            "V* bet Dor": pulsating(.cepheid, days: 9.843, mag: 0.4, swingK: 900, radius: 0.1, cycle: 7),
            "V* X Cyg": pulsating(.cepheid, days: 16.39, mag: 0.6, swingK: 1100, radius: 0.15, cycle: 8),
            "V* RS Pup": pulsating(.cepheid, days: 41.5, mag: 0.7, swingK: 1200, radius: 0.18, cycle: 9),
            "V* T Mon": pulsating(.cepheid, days: 27.02, mag: 0.6, swingK: 1100, radius: 0.15, cycle: 8),
            "V* FF Aql": pulsating(.cepheid, days: 4.471, mag: 0.2, swingK: 500, radius: 0.06),
            "V* SU Cas": pulsating(.cepheid, days: 1.949, mag: 0.2, swingK: 500, radius: 0.05, cycle: 5),
            "V* Y Sgr": pulsating(.cepheid, days: 5.773, mag: 0.4, swingK: 900, radius: 0.1),
            "V* U Sgr": pulsating(.cepheid, days: 6.745, mag: 0.5, swingK: 1000, radius: 0.12),
            "V* kap Pav": pulsating(.cepheid, days: 9.09, mag: 0.5, swingK: 1000, radius: 0.12, cycle: 7),
            // Polaris: a Cepheid with a tiny amplitude (0.03 mag today).
            "V* alf UMi": pulsating(.cepheid, days: 3.97, mag: 0.03, swingK: 60, radius: 0.01, cycle: 5),
            // Miras (long-period variables).
            "V* omi Cet": .mira,
            "V* chi Cyg": pulsating(.mira, days: 408, mag: 1.2, swingK: 800, radius: 0.2, cycle: 10),
            "V* R Hya": pulsating(.mira, days: 380, mag: 1.0, swingK: 700, radius: 0.2, cycle: 10),
            "V* R Cas": pulsating(.mira, days: 430, mag: 1.0, swingK: 700, radius: 0.2, cycle: 10),
            "V* U Ori": pulsating(.mira, days: 368, mag: 1.0, swingK: 700, radius: 0.2, cycle: 10),
            "V* T Cep": pulsating(.mira, days: 388, mag: 1.0, swingK: 700, radius: 0.2, cycle: 10),
            // Semi-regular giants and supergiants.
            "V* alf Ori": .betelgeuse,
            "V* alf Sco": pulsating(.semiRegular, days: 1650, mag: 0.4, swingK: 120, radius: 0.08, cycle: 12),
            "V* VV Cep": pulsating(.semiRegular, days: 118, mag: 0.3, swingK: 100, radius: 0.06, cycle: 12),
            "V* R Sct": pulsating(.semiRegular, days: 146, mag: 0.8, swingK: 400, radius: 0.12, cycle: 10),
            // Eclipsing binaries (companion radius and separation in primary radii).
            "V* bet Per": .algol,
            // β Lyrae: two massive stars in contact, continuous light change; drawn with its thick companion.
            "V* bet Lyr": eclipsing(days: 12.94, mag: 0.9, primary: 0.55, secondary: 0.3, width: 0.3,
                                   companion: 0.75, companionK: 30_000, separation: 4.2, inclination: 86),
            "V* lam Tau": eclipsing(days: 3.953, mag: 0.6, primary: 0.45, secondary: 0.06, companion: 0.9,
                                    companionK: 8_000, separation: 5.2, inclination: 76),
            "V* del Lib": eclipsing(days: 2.327, mag: 0.8, primary: 0.6, secondary: 0.05, companion: 1.1,
                                    companionK: 4_800, separation: 3.3, inclination: 80),
            "V* u Her": eclipsing(days: 2.051, mag: 0.6, primary: 0.45, secondary: 0.15, width: 0.15, companion: 0.9,
                                  companionK: 12_000, separation: 2.6, inclination: 78),
            "V* zet Phe": eclipsing(days: 1.670, mag: 0.5, primary: 0.4, secondary: 0.12, width: 0.12, companion: 0.7,
                                    companionK: 11_000, separation: 3.1, inclination: 85),
            "V* AR Lac": eclipsing(days: 1.983, mag: 0.6, primary: 0.45, secondary: 0.4, width: 0.12, companion: 0.6,
                                   companionK: 5_800, separation: 3.0, inclination: 87),
            // ε Aurigae: a 27-year orbit, a two-year eclipse by a dark dusty disk (no star drawn).
            "V* eps Aur": StarVariability(kind: .eclipsing, periodDays: 9_896, amplitudeMag: 0.8, primaryDepth: 0.5,
                                          secondaryDepth: 0, eclipseWidth: 0.075, displayCycleSeconds: 12),
        ]
        map["V* RR Lyr"] = .rrLyrae
        // Names for catalogs whose aliases lack the GCVS designation.
        for (name, alias) in ["Mira": "V* omi Cet", "Algol": "V* bet Per", "Betelgeuse": "V* alf Ori", "Antares": "V* alf Sco",
                              "Polaris": "V* alf UMi", "Sheliak": "V* bet Lyr", "Mekbuda": "V* zet Gem", "Almaaz": "V* eps Aur"] {
            map[name] = map[alias]
        }
        return map
    }()

    /// Debris disks and belts of known stars (PlanetKit presets).
    static let belts: [String: [AsteroidBelt]] = [
        "* alf PsA": [.fomalhautRing], "* alf Lyr": [.vegaDisk], "* bet Pic": [.betaPictorisDisk],
        "* eps Eri": [.epsilonEridaniInner, .epsilonEridaniOuter], "eps Eri": [.epsilonEridaniInner, .epsilonEridaniOuter],
        "Ran": [.epsilonEridaniInner, .epsilonEridaniOuter],
        "Fomalhaut": [.fomalhautRing], "Vega": [.vegaDisk],
    ]

    static func variability(aliases: [String]) -> StarVariability? {
        aliases.lazy.compactMap { variables[$0] }.first
    }
    static func belts(aliases: [String]) -> [AsteroidBelt] {
        aliases.lazy.compactMap { belts[$0] }.first ?? []
    }

    /// "Cepheid", "Mira-variabel", … for the info panel.
    static func title(_ kind: StarVariability.Kind) -> String {
        switch kind {
        case .cepheid: String(localized: "Cepheid (pulserande)")
        case .rrLyrae: String(localized: "RR Lyrae-variabel (pulserande)")
        case .mira: String(localized: "Mira-variabel (långperiodisk)")
        case .semiRegular: String(localized: "Halvregelbunden variabel")
        case .eclipsing: String(localized: "Förmörkelsevariabel")
        }
    }
    static func explanation(_ kind: StarVariability.Kind) -> String {
        switch kind {
        case .cepheid, .rrLyrae:
            String(localized: "Stjärnan pulserar: den sväller och krymper, blir hetare och svalare. Ljuset stiger snabbt och sjunker långsamt.")
        case .mira:
            String(localized: "En sval jätte som långsamt pulserar med stor ljusvariation, mest i synligt ljus.")
        case .semiRegular:
            String(localized: "En jätte vars ljus varierar ojämnt: en huvudperiod och långsammare vågor ovanpå.")
        case .eclipsing:
            String(localized: "En följeslagare passerar framför stjärnan en gång per varv, så ljuset dyker regelbundet.")
        }
    }

    /// What the close-up shows for this surface (PlanetKit's StarSurface), as titled notes for the star panel.
    static func surfaceNotes(_ s: StarSurface, radiusSolar: Double) -> [(String, String)] {
        var notes: [(String, String)] = []
        if s.convective {
            notes.append((String(localized: "Granulation"), radiusSolar > 5
                ? String(localized: "Konvektionsceller: het gas stiger i cellernas mitt och sjunker i de mörka kanterna. Hos en jätte är cellerna jättelika, bara ett fåtal över hela skivan.")
                : String(localized: "Konvektionsceller, ungefär 1 000 km stora på Solen: het gas stiger i mitten och sjunker i de mörka kanterna.")))
            if s.spotGroupCount > 0 {
                let latitude = Int((s.spotLatitudeRadians * 180 / .pi).rounded())
                notes.append((String(localized: "Solfläckar"), String(localized: "\(s.spotGroupCount) fläckgrupper i bälten kring \(latitude)° latitud. Fläckarna är svalare områden där magnetfältet hindrar konvektionen. De ligger i par lutade mot ekvatorn (Joys lag) och vandrar mot ekvatorn under cykeln (Spörers lag). Vid randen syns ljusa faculae.")))
            }
            notes.append((String(localized: "Differentiell rotation"), String(localized: "Ekvatorn roterar snabbare än polerna (\(Int((s.differentialRotation * 100).rounded())) % långsammare vid polen), så fläckarna glider isär med tiden.")))
            if s.flareRate > 0 {
                notes.append((String(localized: "Utbrott"), s.flareRate >= 2
                    ? String(localized: "En aktiv röd dvärg: korta, kraftiga utbrott nära fläckgrupperna, flera i minuten här.")
                    : String(localized: "Ibland blixtrar en fläckgrupp till när magnetfältet kopplas om.")))
            }
            if s.prominenceCount > 0 {
                notes.append((String(localized: "Protuberanser och kromosfär"), String(localized: "Gasbågar i 3D längs magnetfältet, förankrade i fläckbältena och kring polerna, som följer stjärnans rotation. Vid randen lyser de i H-alfa; framför skivan syns de som mörka filament. Precis utanför fotosfären ligger en tunn röd kromosfär.")))
            }
        } else {
            notes.append((String(localized: "Strålningszon ända ut"), String(localized: "Heta stjärnor saknar yttre konvektionszon, så ytan är jämn: ingen granulation, inga fläckar eller utbrott. De roterar ofta snabbt.")))
        }
        notes.append((String(localized: "Korona"), String(localized: "Den heta, tunna yttre atmosfären, med strålar längs ekvatorn och plymer vid polerna.")))
        return notes
    }
}
