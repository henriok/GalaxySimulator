import SwiftUI
import simd

/// Breadcrumb "Galax › Solsystemet › Jorden › Ytan" with back navigation.
struct WorldBreadcrumb: View {
    let model: AppModel
    var body: some View {
        let world = model.world
        HStack(spacing: 6) {
            ForEach(Array(crumbs(world).enumerated()), id: \.offset) { index, crumb in
                if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
                Button(localized(crumb.title)) { world.go(to: crumb.level, app: model) }
                    .buttonStyle(.plain)
                    .foregroundStyle(crumb.level == world.level ? Color.primary : Color.accentColor)
                    .disabled(crumb.level == world.level || world.isTransitioning)
            }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
    }
    private func crumbs(_ world: WorldState) -> [(title: String, level: WorldLevel)] {
        var result: [(String, WorldLevel)] = [(String(localized: "Galax"), .galaxy)]
        guard let system = world.currentSystem else { return result }
        result.append((system.name, .system(system.id)))
        if case .star = world.level { result.append((system.star.name, world.level)) }
        if let planet = world.currentPlanet, let p = world.level.planetID {
            result.append((planet.name, .planet(system.id, p)))
            if case .surface = world.level { result.append(("Ytan", world.level)) }
        }
        return result
    }
}

/// Everything drawn on top of the system, planet and surface renderer.
struct WorldOverlay: View {
    @Bindable var model: AppModel
    var body: some View {
        let world = model.world
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                WorldSkyLabels(model: model).allowsHitTesting(false)
                if case .system = world.displayed, world.currentSystem?.blackHole == nil {
                    systemLabels(size: geometry.size).allowsHitTesting(false)
                }
                VStack(alignment: .leading, spacing: 10) {
                    WorldBreadcrumb(model: model)
                    if world.showPerformance {
                        VStack(alignment: .leading, spacing: 3) {
                            if world.renderFPS > 0 {
                                Text("PK \(Int(world.renderFPS)) fps · visat \(Int(world.renderPresentedFPS)) fps")
                            } else {
                                Text("Visat \(Int(world.renderPresentedFPS)) fps")
                            }
                            Text("CPU \(world.renderCPUMS.formatted(.number.precision(.fractionLength(1)))) ms · GPU max \(world.renderGPUMS.formatted(.number.precision(.fractionLength(1)))) ms")
                            Text("Budget 16,7 ms · \(world.renderQualityLevel == 0 ? String(localized: "Batteri") : String(localized: "Balanserad"))")
                        }.font(.caption.monospacedDigit())
                        .padding(8).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityElement(children: .combine)
                    }
                    if case .system = world.level, let hole = world.currentSystem?.blackHole {
                        blackHoleToggles(hole)
                    } else if case .system = world.level {
                        Text("Ej skalenligt: avstånd logaritmiskt komprimerade, storlekar kraftigt förstorade")
                            .font(.caption).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                        systemToggles
                    } else if case .star = world.level {
                        Picker("Stil", selection: Binding(get: { world.realisticStar }, set: { world.realisticStar = $0 })) {
                            Text("Filmisk").tag(false)
                            Text("Realistisk").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 200).font(.caption)
                        .disabled(world.currentSystem?.closeUp != .surface || world.showNebulaGas)
                        if world.currentSystem?.nebulaShell != nil {
                            Toggle("Visa gasen", isOn: Binding(get: { world.showNebulaGas }, set: { world.showNebulaGas = $0 }))
                                .toggleStyle(.checkbox).font(.caption)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    skyToggles
                }.padding(16)
                VStack(alignment: .leading, spacing: 6) {
                    timeControls
                    Text(localized(helpText)).font(.caption).foregroundStyle(.secondary)
                }
                .font(.caption).padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                if let panel = infoPanel {
                    panel.frame(width: 300).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                if case .surface = world.level { surfaceHUD.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing) }
            }
        }
    }

    /// Black-hole system: PlanetKit's disk (X-ray binaries only) and companion toggles.
    private func blackHoleToggles(_ hole: BlackHoleInfo) -> some View {
        let world = model.world
        return HStack(spacing: 12) {
            if hole.accreting {
                Toggle("Visa ackretionsskiva", isOn: Binding(get: { world.showAccretionDisk }, set: { world.showAccretionDisk = $0 }))
            }
            Toggle("Visa följeslagare", isOn: Binding(get: { world.showCompanion }, set: { world.showCompanion = $0 }))
            Text("Linsning beräknad; avstånd, storlekar och snabba omlopp ej skalenliga").foregroundStyle(.secondary)
        }
        .toggleStyle(.checkbox).font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
    }

    /// System view: the habitable zone and belts / debris disks (PlanetKit 0.12).
    private var systemToggles: some View {
        let world = model.world
        return HStack(spacing: 12) {
            Toggle("Visa omloppsbanor", isOn: Binding(get: { world.showOrbits }, set: { world.showOrbits = $0 }))
            Toggle("Visa livszon", isOn: Binding(get: { world.showHabitableZone }, set: { world.showHabitableZone = $0 }))
            if world.currentSystem?.belts.isEmpty == false {
                Toggle("Visa bälten och stoftskivor", isOn: Binding(get: { world.showBelts }, set: { world.showBelts = $0 }))
            }
        }
        .toggleStyle(.checkbox).font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
    }

    /// "Visa stjärnnamn", the world names of loaded packs and "Visa nebulosor" for the background sky.
    private var skyToggles: some View {
        let world = model.world
        return HStack(spacing: 12) {
            Toggle("Visa namn", isOn: $model.labelsEnabled).help("Stjärnnamn på himlen (⌘L), som i galaxvyn")
            if !model.worldTags.isEmpty { Toggle("Visa världsnamn", isOn: $model.showWorldNames) }
            if model.hasActiveNebulae {
                Toggle("Visa nebulosor", isOn: Binding(get: { world.showSkyNebulae && model.nebulaFilter.enabled },
                                                       set: { world.showSkyNebulae = $0; if $0 { model.nebulaFilter.enabled = true } }))
            }
        }
        .toggleStyle(.checkbox).font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var helpText: String {
        switch model.world.level {
        case .system: "Dra: rotera · Skift-dra: panorera · Rulla: zooma · Klicka: välj planet eller stjärna · Dubbelklicka: åk dit · Esc: tillbaka"
        case .star: model.world.realisticStar
            ? "Dra: rotera · Rulla: zooma (ut: tillbaka till systemet) · Esc: tillbaka\nPlanetKit, realistisk stil: randfördunkling, granulation och fläckar som en teleskopliknande bild. Mönstret är typiskt för temperatur och storlek, inte observerat; fläckar och utbrott slumpas ur stjärnans namn. Rotation och utbrott är kraftigt uppsnabbade."
            : "Dra: rotera · Rulla: zooma (ut: tillbaka till systemet) · Esc: tillbaka\nPlanetKit, filmisk stil: plasma och utbrott är överdrivna för dramatik. Välj Realistisk för en mer fysikalisk bild. Ljusstyrkan följer stjärnans variation; rotation och utbrott är kraftigt uppsnabbade."
        case .planet: "Dra: rotera · Rulla: zooma (in till ytan) · Klicka på en stjärna: info · Dubbelklicka: landa där · Esc: tillbaka"
        case .surface: "Dra: titta runt · Rulla: synfält (ut: lämna ytan) · Klicka på en stjärna: info · Esc: tillbaka"
        case .galaxy: ""
        }
    }

    private var timeControls: some View {
        let world = model.world
        return HStack(spacing: 8) {
            Button { world.paused.toggle() } label: { Image(systemName: world.paused ? "play.fill" : "pause.fill") }.buttonStyle(.plain)
            Text("Tid:")
            Picker("", selection: Binding(get: { world.speed }, set: { world.speed = $0 })) {
                Text("1 min/s").tag(1.0 / 1440)
                Text("1 h/s").tag(1.0 / 24)
                Text("1 dygn/s").tag(1.0)
                Text("1 vecka/s").tag(7.0)
                Text("1 mån/s").tag(30.0)
                Text("1 år/s").tag(365.25)
            }.labelsHidden().frame(width: 110)
            Text(dateText).monospacedDigit().foregroundStyle(.secondary)
        }
    }
    private var dateText: String { elapsedTimeText(days: model.world.days) }

    /// Names next to the planets in the system view.
    private func systemLabels(size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            Canvas { context, size in
                let world = model.world
                guard let system = world.currentSystem else { return }
                for planet in system.planets {
                    let center = schematicPlanetPosition(planet, innermost: system.innermostAu, days: world.days)
                    guard let point = world.camera.project(center, size: size) else { continue }
                    let r = world.camera.projectedRadius(center, radius: SchematicScale.planetRadius(earthRadii: planet.radiusEarth), size: size)
                    let highlighted = planet.id == world.selectedPlanet || planet.id == world.hoveredPlanet
                    let text = Text(planet.name).font(.system(size: 12, weight: highlighted ? .semibold : .regular))
                        .foregroundStyle(highlighted ? Color.yellow : Color.white.opacity(0.8))
                    context.draw(context.resolve(text), at: CGPoint(x: point.x, y: point.y + r + 6), anchor: .top)
                }
                if let point = world.camera.project(.zero, size: size) {
                    let r = world.camera.projectedRadius(.zero, radius: Double(WorldRenderer.schematicStarRadius(system.star)), size: size)
                    context.draw(context.resolve(Text(system.star.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)),
                                 at: CGPoint(x: point.x, y: point.y + r + 8), anchor: .top)
                }
            }
        }
    }

    private var infoPanel: AnyView? {
        let world = model.world
        if let pick = world.selectedSky { return AnyView(SkyObjectCard(model: model, pick: pick)) }
        switch world.level {
        case .system:
            guard let system = world.currentSystem else { return nil }
            if let id = world.selectedPlanet, let planet = system.planets.first(where: { $0.id == id }) {
                return AnyView(PlanetInfoPanel(model: model, system: system, planet: planet))
            }
            return AnyView(SystemInfoPanel(model: model, system: system))
        case .planet:
            guard let system = world.currentSystem, let planet = world.currentPlanet else { return nil }
            return AnyView(PlanetInfoPanel(model: model, system: system, planet: planet))
        case .star:
            guard let system = world.currentSystem else { return nil }
            return AnyView(StarInfoPanel(model: model, system: system))
        default: return nil
        }
    }

    private var surfaceHUD: some View {
        let world = model.world
        let lat = world.observerLat, lon = world.observerLon
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return VStack(alignment: .trailing, spacing: 4) {
            Text("Står på \(world.currentPlanet?.name ?? "planeten")").font(.callout.bold())
            Text("\(abs(lat).formatted(format))° \(lat >= 0 ? "N" : "S") · \(abs(lon).formatted(format))° \(lon >= 0 ? String(localized: "Ö") : String(localized: "V"))")
            Text("\(world.currentSystem?.star.name ?? "Stjärnan"): höjd \(world.sunAltitudeDeg.formatted(format))°, azimut \(world.sunAzimuthDeg.formatted(.number.precision(.fractionLength(0))))°")
            Text("Tittar mot \(compass(world.lookYaw)) · synfält \(Int(world.surfaceFieldOfView))°").foregroundStyle(.secondary)
            if world.currentSystem?.id == "sol" && world.currentPlanet?.id == "earth" {
                Button("Göteborg") { world.observerLat = 57.7; world.observerLon = 12.0 }.font(.caption)
            }
        }
        .font(.caption).padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
    private func compass(_ yaw: Double) -> String {
        let degrees = (yaw * 180 / .pi).truncatingRemainder(dividingBy: 360) + 360
        return localized(["norr", "nordost", "öster", "sydost", "söder", "sydväst", "väster", "nordväst"][Int((degrees + 22.5) / 45) % 8])
    }
}
