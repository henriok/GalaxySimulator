import Foundation
import PlanetCore

/// Swedish facts and explanations for PlanetKit 0.23–0.28 objects, for the star and system panels.
enum ObjectNotes {
    static let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))

    /// Titled notes for everything the system carries besides its star and planets.
    static func notes(_ system: StarSystem) -> [(String, String)] {
        var out: [(String, String)] = []
        if let ns = system.neutronStar { out.append(neutronStar(ns)) }
        if let binary = system.closeBinary { out.append(closeBinary(binary)) }
        if let wind = system.starWind { out.append(starWind(wind)) }
        if let gas = system.nebulaShell { out.append(nebula(gas)) }
        if let d = system.protoplanetaryDisk { out.append(disk(d)) }
        if !system.comets.isEmpty {
            let names = system.comets.map(\.name).joined(separator: ", ")
            out.append(("Kometer", "\(names). En komet är en smutsig snöboll några kilometer stor. Nära stjärnan förångas isen till en koma och två svansar: en rak blå jonsvans som pekar rakt bort från stjärnan, och en krökt gulaktig stoftsvans som släpar efter längs banan."))
        }
        return out
    }

    static func neutronStar(_ ns: NeutronStarSystem) -> (String, String) {
        let spin = ns.spinPeriodSeconds < 0.1
            ? "\((1 / ns.spinPeriodSeconds).formatted(.number.precision(.fractionLength(0)))) varv i sekunden"
            : "ett varv på \(ns.spinPeriodSeconds.formatted(short)) sekunder"
        let kind: String = switch ns.kind {
        case .pulsar: "Pulsar: en roterande neutronstjärna vars två strålkäglor sveper över oss som en fyr."
        case .magnetar: "Magnetar: en neutronstjärna med ett magnetfält runt 10¹¹ tesla, tusen gånger starkare än en vanlig pulsars. Ibland spricker skorpan och ger ett jätteutbrott av gammastrålning."
        case .millisecond: "Millisekundpulsar: en gammal neutronstjärna som har snurrats upp av gas från en följeslagare."
        }
        let text = kind + " \(ns.massSolar.formatted(short)) solmassor i ett klot med \(Int(ns.radiusKm)) km radie, \(spin). "
            + "Gravitationen böjer ljuset så kraftigt att ungefär 70 % av ytan syns på en gång, och polernas heta fläckar lyser i röntgen. "
            + "Rotationen är nedsaktad i närbilden så att strålarna går att följa."
        return ("Neutronstjärna", text)
    }

    static func closeBinary(_ b: CloseBinary) -> (String, String) {
        let kind: String = switch b.kind {
        case .contact: "Kontaktdubbelstjärna: stjärnorna är så nära att de delar ett gemensamt, jordnötsformat hölje."
        case .semiDetached: "Halvseparerad dubbelstjärna: den ena stjärnan fyller sin droppformade Roche-lob och gas strömmar över till den andra."
        case .detached: "Tät dubbelstjärna: stjärnorna drar varandra till ägg-form utan att röra vid varandra."
        }
        let period = b.periodDays < 2 ? "\((b.periodDays * 24).formatted(short)) timmar" : "\(b.periodDays.formatted(short)) dygn"
        return ("Tät dubbelstjärna", kind + " Ett varv tar \(period); massförhållandet är \(b.massRatio.formatted(short)). "
                + "Ljuskurvan räknas fram ur formerna: stjärnorna skymmer varandra och visar olika stor yta under varvet.")
    }

    static func starWind(_ w: StarWind) -> (String, String) {
        let kind: String = switch w.kind {
        case .redSupergiant: "En röd superjätte, så stor att den i Solens ställe skulle nå förbi Mars ut i asteroidbältet. Ytan är ojämn av ett fåtal jättelika konvektionsceller, och stjärnan omges av ett fläckigt hölje av stoft som den stöter ut."
        case .blueSupergiant: "En het blå superjätte. Strålningstrycket driver en snabb, tunn vind från ytan."
        case .wolfRayet: "En Wolf–Rayet-stjärna: en massiv stjärna som har blåst bort sitt väte. Vinden är så tät att den döljer själva stjärnan; det vi ser är en glödande vind utan skarp kant."
        case .luminousBlueVariable: "En ljusstark blå variabel: en av galaxens tyngsta stjärnor, nära gränsen där strålningen blåser bort den. Den får oregelbundna utbrott."
        }
        let pinwheel = w.pinwheel ? " Två stjärnors vindar möts och stoftet lindas upp till en roterande spiral." : ""
        return ("Stjärnvind", kind + " Vinden blåser med omkring \(Int(w.terminalVelocityKmS)) km/s." + pinwheel)
    }

    static func nebula(_ n: PlanetCore.Nebula) -> (String, String) {
        let size = (2 * n.radiusLy).formatted(short)
        let lines = "Gasen lyser i några få spektrallinjer: syre [O III] i blågrönt längre in, väte (Hα) och kväve [N II] i rött ut mot kanten."
        let centre: String = switch n.centre {
        case .whiteDwarf: " I mitten sitter den heta kärnan som blir en vit dvärg."
        case .neutronStar: " I mitten sitter neutronstjärnan som blev kvar efter explosionen."
        case .star: " I mitten sitter den massiva stjärnan som har stött ut gasen."
        case .none: ""
        }
        return ("Nebulosa: \(n.name)", "Omkring \(size) ljusår tvärsöver, expanderar med \(Int(n.expansionKmS)) km/s. " + lines + centre
                + " Välj \"Visa gasen\" för att se den i närbild.")
    }

    static func disk(_ d: ProtoplanetaryDisk) -> (String, String) {
        let gaps = d.gaps.isEmpty ? "" : " \(d.gaps.count) mörka ringar är luckor som planeter under bildning har sopat rena."
        let jets = d.jets ? " Från polerna skjuter smala jetstrålar ut gas som faller in mot stjärnan." : ""
        return ("Protoplanetär skiva", "En ung stjärna, bara några miljoner år gammal, omgiven av den skiva av gas och stoft som planeterna bildas i. "
                + "Den sträcker sig från \(d.innerAU.formatted(short)) till \(Int(d.outerAU)) AE och är tjockare längre ut." + gaps + jets
                + " Stjärnan själv flimrar oregelbundet när gas klumpvis faller ned på den.")
    }

    /// The system panel's one-line type, when an object decides what the system is.
    static func kind(_ system: StarSystem) -> String? {
        if let ns = system.neutronStar {
            return switch ns.kind { case .pulsar: "Pulsar"; case .magnetar: "Magnetar"; case .millisecond: "Millisekundpulsar" }
        }
        if system.closeBinary != nil { return "Tät dubbelstjärna" }
        if system.protoplanetaryDisk != nil { return "Ung stjärna med protoplanetär skiva" }
        if let w = system.starWind {
            return switch w.kind {
            case .redSupergiant: "Röd superjätte"; case .blueSupergiant: "Blå superjätte"
            case .wolfRayet: "Wolf–Rayet-stjärna"; case .luminousBlueVariable: "Ljusstark blå variabel"
            }
        }
        return nil
    }
}
