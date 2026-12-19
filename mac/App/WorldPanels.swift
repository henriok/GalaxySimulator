import PlanetRender
import SwiftUI

/// Swedish info panel for a planet in the system and planet views.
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
                if let fab = planet.fab { fabRow(fab) }
                if let description = planet.description { Text(description).font(.callout) }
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
                        Text(title).font(.caption).foregroundStyle(.secondary)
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
                     ? "Påhittat system: PlanetForge (PlanetKit) har skapat planeterna ur stjärnans temperatur, massa och luminositet. Samma stjärna ger alltid samma system."
                     : system.generated
                     ? "Genererat system: planetdata från NASA Exoplanet Archive, utseendet härlett ur radie och temperatur."
                     : "Ytan ritas ur en beskrivning (kontinenter, bergskedjor, biomer), inte ur en bild. Höjder är överdrivna.")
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
            Text(title).font(.callout.bold())
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var rows: [(String, String)] {
        let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
        var rows: [(String, String)] = [
            ("Avstånd till \(system.star.name)", "\(planet.semiMajorAxisAu.formatted(short)) AE"),
            ("Omloppstid", planet.periodDays < 1000 ? "\(planet.periodDays.formatted(short)) dygn" : "\((planet.periodDays / 365.25).formatted(short)) år"),
            ("Radie", "\(planet.radiusEarth.formatted(short)) jordradier (\(Int(planet.radiusEarth * 6371).formatted()) km)"),
        ]
        if let mass = planet.massEarth { rows.append(("Massa", "\(mass.formatted(short)) jordmassor")) }
        if planet.eccentricity > 0 { rows.append(("Excentricitet", planet.eccentricity.formatted(short))) }
        if let tilt = planet.axialTiltDeg { rows.append(("Axellutning", "\(tilt.formatted(short))°")) }
        if let hours = planet.rotationHours {
            let text = abs(hours) < 48 ? "\(abs(hours).formatted(short)) timmar" : "\((abs(hours) / 24).formatted(short)) dygn"
            rows.append(("Rotation", hours < 0 ? "\(text) (baklänges)" : text))
        }
        if let temperature = planet.eqTempK { rows.append(("Jämviktstemperatur", "\(Int(temperature)) K")) }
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
            Text([system.star.name, system.star.spectralClass].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
            Text(starSummary).font(.caption).foregroundStyle(.secondary)
            if let hole = system.blackHole {
                Text(hole.accreting ? "Svart hål i röntgendubbelstjärna" : "Vilande svart hål").font(.callout.bold())
                Text(blackHoleSummary(hole)).font(.caption)
                Text(hole.accreting
                     ? "Hålet drar gas från följeslagaren till en het ackretionsskiva. Skivan är ljusare och blåare på den sida som rör sig mot dig."
                     : "Hålet sväljer nästan ingen gas och syns bara genom att det böjer ljuset bakom sig och drar följeslagaren i bana. Gaia hittade det genom stjärnans vinglande.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Renderat av PlanetKit: ljusstrålar följs genom Schwarzschild-metriken, så skuggan, fotonringen och linsningen är beräknade, inte målade.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else if system.planets.isEmpty {
                if system.knownHostWithoutData {
                    Text("Kända planeter saknas i appen").font(.callout.bold())
                    Text("Stjärnan har bekräftade exoplaneter i NASA Exoplanet Archive, men systemet är inte bland de 100 som appen visar. Inga planeter hittas på här.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Inga planeter").font(.callout.bold())
                    Text("PlanetForge gav den här stjärnan inga planeter.").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("\(system.planets.count) planeter. Klicka på en planet för information, dubbelklicka för att åka dit.").font(.callout)
            }
            ForEach(system.planets) { planet in
                Button { model.world.selectedPlanet = planet.id } label: {
                    HStack {
                        Text(planet.name); Spacer()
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
                     "Schwarzschildradie \(BlackHolePhysics.schwarzschildRadiusKm(massSolar: hole.massSolar).formatted(short)) km"]
        if let period = hole.periodDays { parts.append("P = \(period.formatted(short)) d") }
        if let e = hole.eccentricity { parts.append("e = \(e.formatted(short))") }
        if let a = hole.separationAu(companionMassSolar: system.star.massSolar ?? 1) { parts.append("a ≈ \(a.formatted(short)) AU") }
        return parts.joined(separator: " · ")
    }
    /// "5772 K · 1 solradie · 1 solluminositet".
    private var starSummary: String {
        let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
        return "\(Int(system.star.teffK.rounded())) K · \(system.star.radiusSolar.formatted(short)) solradier · \(system.star.luminositySolar.formatted(short)) solluminositeter"
    }
}

func kindTitle(_ kind: Planet.Kind) -> String {
    switch kind {
    case .rocky: "Stenplanet"
    case .gasGiant: "Gasjätte"
    case .iceGiant: "Isjätte"
    case .dwarf: "Dvärgplanet"
    }
}

func biomeTitle(_ biome: String) -> String {
    ["desert": "Öken", "forest": "Regnskog", "boreal": "Barrskog", "tundra": "Tundra", "grassland": "Gräsmark", "ice": "Is"][biome] ?? biome
}
