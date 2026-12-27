import PlanetCore
import PlanetRender
import SwiftUI

struct SystemProvenance: View {
    let system: StarSystem
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProvenanceLabel(provenance: system.planetProvenance)
            if system.forged {
                Text("Planeter: PlanetForge. Världarna är påhittade, även när värdstjärnan är observerad.")
            } else if system.generated {
                Text("Planetdata: NASA Exoplanet Archive. Ytor, moln och färger är modellerade, inte observerade.")
            } else {
                Text("Källa: .planetsystem-fil. Innehållet är författat eller modellerat; filen är inte i sig ett observationsbevis.")
            }
            ProvenanceLabel(provenance: .modeled)
            Text("Visualisering: PlanetKit. Detaljer och skalor är modellerade; katalogdata kan vara uppmätta eller härledda.")
            Link("PlanetKit: modeller och källor", destination: URL(string: "https://github.com/henriok/PlanetKit/tree/v1.0.0-rc.2/Sources/PlanetCore")!)
        }.font(.caption)
    }
}

/// Localized info panel for a planet in the system and planet views.
struct PlanetInfoPanel: View {
    let model: AppModel
    let system: StarSystem
    let planet: Planet
    var body: some View {
        let world = model.world
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(planet.name).font(.title3.bold())
                    Spacer()
                    if case .system = world.level {
                        Button { world.selectedPlanet = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }
                }
                Text(kindTitle(planet.type)).foregroundStyle(.secondary)
                SystemProvenance(system: system)
                if let fab = planet.fab { fabRow(fab) }
                if let description = planet.displayDescription(forged: system.forged) { Text(description).font(.callout) }
                HStack {
                    if case .system = world.level {
                        Button("Zooma in till \(planet.name)") { world.go(to: .planet(system.id, planet.id), app: model) }
                    }
                    if case .planet = world.level, planet.hasSolidSurface || planet.atmosphere != nil {
                        Button("Stå på ytan") { world.goToSurface(app: model) }
                    }
                }.disabled(world.isTransitioning)
                Divider()
                ForEach(rows, id: \.0) { title, value in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localized(title)).font(.caption).foregroundStyle(.secondary)
                        Text(value).font(.callout).textSelection(.enabled)
                    }
                }
                if let surface = planet.surface, !(surface.continents.isEmpty && surface.ranges.isEmpty) {
                    Divider()
                    Text("Rymdskeppets kartläggning").font(.headline)
                    if let note = surface.iceCaps?.note { surveyRow("Polerna", note) }
                    ForEach(surface.continents, id: \.name) { surveyRow($0.name, $0.note) }
                    ForEach(surface.ranges, id: \.name) { surveyRow($0.name, $0.note) }
                    ForEach(surface.regions, id: \.name) { region in surveyRow(region.name, region.note ?? biomeTitle(region.biome)) }
                }
                if let storms = planet.bands?.storms, !storms.isEmpty {
                    Divider()
                    ForEach(storms, id: \.name) { surveyRow($0.name, $0.note ?? "Stormvirvel") }
                }
                if let note = planet.rings?.note { surveyRow("Ringar", note) }
                Text(system.forged
                     ? String(localized: "Påhittat system: PlanetForge (PlanetKit) har skapat planeterna ur stjärnans temperatur, massa och luminositet. Samma stjärna ger alltid samma system.")
                     : system.generated
                     ? String(localized: "Genererat system: planetdata från NASA Exoplanet Archive, utseendet härlett ur radie och temperatur.")
                     : String(localized: "Ytan ritas ur en beskrivning (kontinenter, bergskedjor, biomer), inte ur en bild. Höjder är överdrivna."))
                    .font(.caption2).foregroundStyle(.secondary)
            }.padding(16)
        }
        .frame(maxHeight: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    /// "FAB EFA" with the three letters spelled out.
    private func fabRow(_ fab: String) -> some View {
        let c = Array(fab)
        return VStack(alignment: .leading, spacing: 2) {
            Text("FAB \(fab)").font(.callout.monospaced().bold())
            Text("F:\(c[0]) \(Planet.fabPhysicalTitle(c[0])) · A:\(c[1]) \(Planet.fabAtmosphereTitle(c[1])) · B:\(c[2]) \(Planet.fabBiologyTitle(c[2]))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func surveyRow(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(localized(title)).font(.callout.bold())
            Text(localized(note)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var rows: [(String, String)] {
        let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
        var rows: [(String, String)] = [
            (String(localized: "Avstånd till \(system.star.name)"), String(localized: "\(planet.semiMajorAxisAu.formatted(short)) AE")),
            ("Omloppstid", planet.periodDays < 1000 ? String(localized: "\(planet.periodDays.formatted(short)) dygn") : String(localized: "\((planet.periodDays / 365.25).formatted(short)) år")),
            ("Radie", String(localized: "\(planet.radiusEarth.formatted(short)) jordradier (\(Int(planet.radiusEarth * 6371).formatted()) km)")),
        ]
        if let mass = planet.massEarth { rows.append(("Massa", String(localized: "\(mass.formatted(short)) jordmassor"))) }
        if planet.eccentricity > 0 { rows.append(("Excentricitet", planet.eccentricity.formatted(short))) }
        if let tilt = planet.axialTiltDeg { rows.append(("Axellutning", "\(tilt.formatted(short))°")) }
        if let hours = planet.rotationHours {
            let text = abs(hours) < 48 ? String(localized: "\(abs(hours).formatted(short)) timmar") : String(localized: "\((abs(hours) / 24).formatted(short)) dygn")
            rows.append(("Rotation", hours < 0 ? String(localized: "\(text) (baklänges)") : text))
        }
        if let temperature = planet.eqTempK { rows.append(("Jämviktstemperatur", "\(Int(temperature)) K")) }
        switch habitability(planet, star: system.star) {
        case 1: rows.append(("Livszon", String(localized: "Inom den konservativa livszonen")))
        case 0.5: rows.append(("Livszon", String(localized: "I livszonens optimistiska marginal")))
        default: break
        }
        if let moons = planet.moons, !moons.isEmpty { rows.append(("Månar (urval)", moons.map(\.name).joined(separator: ", "))) }
        return rows
    }
}

struct SystemInfoPanel: View {
    let model: AppModel
    let system: StarSystem
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(system.name).font(.title3.bold())
            SystemProvenance(system: system)
            Text([system.star.name, system.star.spectralClass].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
            Text(starSummary).font(.caption).foregroundStyle(.secondary)
            if system.blackHole == nil {
                Button("Zooma in till \(system.star.name)") { model.world.go(to: .star(system.id), app: model) }
                    .disabled(model.world.isTransitioning)
            }
            if let kind = ObjectNotes.kind(system) { Text(kind).font(.callout.bold()) }
            if let variable = system.variability { VariableStarSection(model: model, variable: variable) }
            if let gas = system.nebulaShell {
                Text("Omges av \(gas.name) – zooma in och välj Visa gasen.").font(.caption).foregroundStyle(.secondary)
            }
            if !system.comets.isEmpty {
                Text(String(localized: "Kometer: \(system.comets.map(\.name).joined(separator: ", "))")).font(.caption).foregroundStyle(.secondary)
            }
            if !system.belts.isEmpty {
                Text(system.belts.map { String(localized: "\(beltTitle($0)) \($0.innerAU.formatted(.number.precision(.significantDigits(1...3))))–\($0.outerAU.formatted(.number.precision(.significantDigits(1...3)))) AE") }
                        .joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let hole = system.blackHole {
                Text(hole.accreting ? String(localized: "Svart hål i röntgendubbelstjärna") : String(localized: "Vilande svart hål")).font(.callout.bold())
                Text(blackHoleSummary(hole)).font(.caption)
                Text(hole.accreting
                     ? String(localized: "Hålet drar gas från följeslagaren till en het ackretionsskiva. Skivan är ljusare och blåare på den sida som rör sig mot dig.")
                     : String(localized: "Hålet sväljer nästan ingen gas och syns bara genom att det böjer ljuset bakom sig och drar följeslagaren i bana. Gaia hittade det genom stjärnans vinglande."))
                    .font(.caption).foregroundStyle(.secondary)
                Text("Renderat av PlanetKit: ljusstrålar följs genom Schwarzschild-metriken, så skuggan, fotonringen och linsningen är beräknade, inte målade.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else if system.planets.isEmpty {
                if system.knownHostWithoutData {
                    Text("Kända planeter saknas i appen").font(.callout.bold())
                    Text("Stjärnan har bekräftade exoplaneter i NASA Exoplanet Archive, men arkivet länkar dem till en annan katalogstjärna i samma system. Inga planeter hittas på här.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Inga planeter").font(.callout.bold())
                    Text("PlanetForge gav den här stjärnan inga planeter.").font(.caption).foregroundStyle(.secondary)
                }
            } else if model.world.showHabitableZone {
                let hz = system.planets.filter { habitability($0, star: system.star) > 0 }
                if hz.isEmpty {
                    Text("Inga planeter i livszonen.").font(.callout)
                } else {
                    Text("Planeter i livszonen (\(hz.count)). Klicka för information, dubbelklicka för att åka dit.").font(.callout)
                }
            } else {
                Text("\(system.planets.count) planeter. Klicka på en planet för information, dubbelklicka för att åka dit.").font(.callout)
            }
            let listed = model.world.showHabitableZone
                ? system.planets.filter { habitability($0, star: system.star) > 0 }
                : system.planets
            ForEach(listed) { planet in
                Button { model.world.selectedPlanet = planet.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(planet.name)
                            ProvenanceLabel(provenance: system.planetProvenance).font(.caption2)
                        }
                        Spacer()
                        if model.world.showHabitableZone {
                            let h = habitability(planet, star: system.star)
                            Text(h >= 1 ? String(localized: "Livszon") : String(localized: "Livszon (marginal)")).font(.caption).foregroundStyle(.green)
                        }
                        Text(planet.fab.map { "FAB \($0)" } ?? kindTitle(planet.type)).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if system.forged {
                Text("Påhittat system (PlanetForge, FAB-modellen). Inga planeter är observerade.").font(.caption2).foregroundStyle(.orange)
            } else if system.generated && !system.planets.isEmpty {
                Text("Schematiskt system genererat från exoplanetkatalogen.").font(.caption2).foregroundStyle(.secondary)
            }
            Text("Klicka på en bakgrundsstjärna eller nebulosa för att se vad det är.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
    /// "10,2 M☉ · Schwarzschildradie 30 km · P = 173 d · e = 0,03 · a ≈ 1,4 AU".
    private func blackHoleSummary(_ hole: BlackHoleInfo) -> String {
        let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
        var parts = ["\(hole.massSolar.formatted(short)) M☉",
                     String(localized: "Schwarzschildradie \(BlackHolePhysics.schwarzschildRadiusKm(massSolar: hole.massSolar).formatted(short)) km")]
        if let period = hole.periodDays { parts.append("P = \(period.formatted(short)) d") }
        if let e = hole.eccentricity { parts.append("e = \(e.formatted(short))") }
        if let a = hole.separationAu(companionMassSolar: system.star.massSolar ?? 1) { parts.append("a ≈ \(a.formatted(short)) AU") }
        return parts.joined(separator: " · ")
    }
    /// "5772 K · 1 solradie · 1 solluminositet".
    private var starSummary: String {
        let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
        return String(localized: "\(Int(system.star.teffK.rounded())) K · \(system.star.radiusSolar.formatted(short)) solradier · \(system.star.luminositySolar.formatted(short)) solluminositeter")
    }
}

/// Star close-up (PlanetKit's StarSurfaceRenderer): what the surface shows and why, for this star's type.
struct StarInfoPanel: View {
    let model: AppModel
    let system: StarSystem
    var body: some View {
        let surface = StarSurfaceBridge.surface(system)
        let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(system.star.name).font(.title3.bold())
                ProvenanceLabel(provenance: .modeled)
                Text("Visualisering: PlanetKit. Detaljer och skalor är modellerade; katalogdata kan vara uppmätta eller härledda.").font(.caption)
                Link("PlanetKit: modeller och källor", destination: URL(string: "https://github.com/henriok/PlanetKit/tree/v1.0.0-rc.2/Sources/PlanetCore")!).font(.caption)
                Text([system.star.spectralClass, "\(Int(system.star.teffK.rounded())) K",
                      String(localized: "\(system.star.radiusSolar.formatted(short)) solradier")].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                if let kind = ObjectNotes.kind(system) { Text(kind).font(.callout.bold()) }
                if let variable = system.variability { VariableStarSection(model: model, variable: variable) }
                Divider()
                ForEach(ObjectNotes.notes(system) + (system.closeUp == .surface ? StarFeatures.surfaceNotes(surface, radiusSolar: system.star.radiusSolar) : []),
                        id: \.0) { title, note in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(localized(title)).font(.callout.bold())
                        Text(localized(note)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(16)
        }
        .frame(maxHeight: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Variable star (PlanetKit 0.13): kind, real period and amplitude, and the light curve with the current phase.
struct VariableStarSection: View {
    let model: AppModel
    let variable: StarVariability
    var body: some View {
        let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
        let period = variable.periodDays < 2 ? String(localized: "\((variable.periodDays * 24).formatted(short)) timmar")
            : variable.periodDays < 1000 ? String(localized: "\(variable.periodDays.formatted(short)) dygn")
            : String(localized: "\((variable.periodDays / 365.25).formatted(short)) år")
        VStack(alignment: .leading, spacing: 4) {
            Text(StarFeatures.title(variable.kind)).font(.callout.bold())
            Text("Period \(period) · amplitud \(variable.amplitudeMag.formatted(short)) mag (bolometrisk)").font(.caption)
            LightCurve(model: model, variable: variable).frame(height: 44)
            Text(StarFeatures.explanation(variable.kind) + String(localized: " En period visas på \(Int(variable.displayCycleSeconds)) sekunder."))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Light curve over one cycle with a marker at the phase shown now.
private struct LightCurve: View {
    let model: AppModel
    let variable: StarVariability
    var body: some View {
        let curve = variable.lightCurve(samples: 160)
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: model.world.paused)) { _ in
            Canvas { context, size in
                let low = curve.min() ?? 0, high = max(curve.max() ?? 1, low + 1e-6)
                func point(_ i: Int, _ v: Double) -> CGPoint {
                    CGPoint(x: size.width * Double(i) / Double(curve.count - 1), y: size.height * (1 - (v - low) / (high - low)) * 0.9 + 2)
                }
                var path = Path()
                for (i, v) in curve.enumerated() { i == 0 ? path.move(to: point(i, v)) : path.addLine(to: point(i, v)) }
                context.stroke(path, with: .color(.orange.opacity(0.85)), lineWidth: 1.5)
                let phase = variable.displayPhase(seconds: model.world.variabilityTime)
                let v = variable.state(phase: phase).luminosity
                let p = point(Int((phase * Double(curve.count - 1)).rounded()), v)
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(.yellow))
            }
        }
        .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
    }
}

func beltTitle(_ belt: AsteroidBelt) -> String {
    switch belt.id {
    case "main-belt": String(localized: "Asteroidbältet")
    case "kuiper-belt": String(localized: "Kuiperbältet")
    default: belt.composition == .dusty ? String(localized: "Stoftskiva") : belt.composition == .icy ? String(localized: "Isbälte") : String(localized: "Asteroidbälte")
    }
}

func kindTitle(_ kind: Planet.Kind) -> String {
    switch kind {
    case .rocky: String(localized: "Stenplanet")
    case .gasGiant: String(localized: "Gasjätte")
    case .iceGiant: String(localized: "Isjätte")
    case .dwarf: String(localized: "Dvärgplanet")
    }
}

func biomeTitle(_ biome: String) -> String {
    ["desert": "Öken", "forest": "Regnskog", "boreal": "Barrskog", "tundra": "Tundra", "grassland": "Gräsmark", "ice": "Is"][biome].map { localized($0) } ?? biome
}
