import SwiftUI

/// Shared text and icon; color is supplementary, including for VoiceOver.
struct ProvenanceLabel: View {
    let provenance: ObjectProvenance
    var body: some View {
        switch provenance {
        case .observed:
            Label("Observerat", systemImage: "binoculars").foregroundStyle(.green)
        case .modeled:
            Label("Modellerat", systemImage: "function").foregroundStyle(.yellow)
        case .invented:
            Label("Påhittat", systemImage: "sparkles").foregroundStyle(.orange)
        }
    }
}
import simd

/// Background star names and the hover ring in the system, planet and surface views.
struct WorldSkyLabels: View {
    let model: AppModel
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { timeline in
            // The projection is not observed (written every frame); the date makes the canvas redraw each tick.
            let tick = timeline.date
            Canvas { context, size in
                _ = tick
                let world = model.world
                guard let projection = world.skyProjection else { return }
                let showsWorld = model.showWorldNames && !model.worldTags.isEmpty
                if model.labelsEnabled || showsWorld {
                    let names = model.labelsEnabled ? model.skyStarNames : [:]
                    let worldNames = showsWorld ? model.skyWorldNames : [:]
                    let candidates = model.skyLabelCandidates(names: names, world: worldNames)
                    for label in skyLabels(candidates: candidates, names: names, worldNames: worldNames, projection: projection) {
                        let color = label.world ? Color(red: 0.55, green: 0.85, blue: 1) : Color.white.opacity(0.75)
                        context.draw(context.resolve(Text(label.text).font(.system(size: 11)).foregroundStyle(color)),
                                     at: CGPoint(x: label.rect.minX + 2, y: label.rect.midY), anchor: .leading)
                    }
                }
                for pick in [world.hoveredSky, world.selectedSky].compactMap({ $0 }) {
                    guard let point = model.skyPoint(pick, projection: projection) else { continue }
                    let r = model.skyMarkerRadius(pick, projection: projection)
                    let ring = Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r))
                    context.stroke(ring, with: .color(pick == world.selectedSky ? .yellow : .white.opacity(0.6)), lineWidth: 1.2)
                }
                // Search hits, as in the galaxy view: rings where they are on this sky, edge arrows towards the others.
                for hit in model.skySearchHits() {
                    guard let marker = projection.marker(hit.direction) else { continue }
                    let emphasised = hit.id == model.hoveredResult
                    let color: Color = hit.nebula ? .pink : .cyan
                    let radius: CGFloat = emphasised ? 13 : 9
                    let shading = GraphicsContext.Shading.color(color.opacity(emphasised ? 1 : 0.75))
                    if marker.onScreen {
                        let ring = Path(ellipseIn: CGRect(x: marker.point.x - radius, y: marker.point.y - radius, width: 2 * radius, height: 2 * radius))
                        // Dashed: too faint to see from here.
                        context.stroke(ring, with: shading, style: StrokeStyle(lineWidth: emphasised ? 2.5 : 1.5, dash: hit.visible ? [] : [3, 3]))
                        context.draw(context.resolve(Text(hit.name).font(.system(size: 11)).foregroundStyle(color)),
                                     at: CGPoint(x: marker.point.x + radius + 4, y: marker.point.y), anchor: .leading)
                    } else {
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        let angle = atan2(marker.point.y - center.y, marker.point.x - center.x)
                        var arrow = Path()
                        arrow.move(to: CGPoint(x: radius, y: 0))
                        arrow.addLine(to: CGPoint(x: -radius * 0.6, y: radius * 0.6))
                        arrow.addLine(to: CGPoint(x: -radius * 0.6, y: -radius * 0.6))
                        arrow.closeSubpath()
                        context.fill(arrow.applying(CGAffineTransform(translationX: marker.point.x, y: marker.point.y).rotated(by: angle)), with: shading)
                    }
                }
            }
        }
    }
}

extension AppModel {
    /// A search hit (sidebar) as seen from the displayed system: direction, and whether it shows on this sky.
    struct SkySearchHit { let id: String; let name: String; let direction: SIMD3<Double>; let nebula: Bool; let visible: Bool }
    func skySearchHits() -> [SkySearchHit] {
        guard let system = world.system(world.displayed.systemID) else { return [] }
        let origin = system.originLy
        var hits: [SkySearchHit] = []
        for result in results where stars.indices.contains(result.index) {
            let offset = stars[result.index].position - origin
            let distance = simd_length(offset)
            guard distance > 0.01 else { continue }  // the system's own star
            let visible = world.sky.contains { $0.renderIndex == result.index && $0.magnitude <= world.skyProjection?.magnitudeLimit ?? 6.5 }
            hits.append(SkySearchHit(id: result.id, name: result.name, direction: offset / distance, nebula: false, visible: visible))
        }
        for nebula in nebulaResults {
            let offset = SIMD3(nebula.positionLy[0], nebula.positionLy[1], nebula.positionLy[2]) - origin
            let distance = simd_length(offset)
            guard distance > 1e-6 else { continue }
            hits.append(SkySearchHit(id: nebula.id, name: nebula.name, direction: offset / distance, nebula: true,
                                     visible: world.showSkyNebulae && nebulaFilter.enabled))
        }
        return hits
    }

    /// Search in a world view: turn the view towards the object on this sky and open its card (the galaxy view flies there).
    func lookAtSky(direction: SIMD3<Double>, pick: SkyPick) {
        world.selectedSky = pick
        guard let projection = world.skyProjection else { return }
        let d = simd_normalize(projection.frame * direction)
        if case .surface = world.level {
            // Surface: yaw 0 = north (+z), towards east (-x); the horizon limits how far down one looks.
            world.turnLook(yaw: atan2(-d.x, d.z), pitch: min(1.4, max(-0.5, asin(max(-1, min(1, d.y))))))
        } else {
            // Orbit camera: the view looks along -position, so put the camera on the opposite side of the target.
            world.turnCamera(yaw: atan2(-d.x, -d.z), pitch: min(1.52, max(-1.52, asin(max(-1, min(1, -d.y))))))
        }
    }

    /// Named sky stars, brightest first, rebuilt only when the sky or the names change (not on every overlay tick).
    func skyLabelCandidates(names: [Int: String], world worldNames: [Int: String]) -> [SkyStar] {
        let key = SkyLabelKey(system: world.displayed.systemID, sky: world.sky.count, names: names.count,
                              world: worldNames.count, worldHash: worldNames.keys.reduce(0, ^))
        if let cache = skyLabelCache, cache.key == key { return cache.stars }
        let stars = namedSkyStars(stars: world.sky, names: names, worldNames: worldNames)
        skyLabelCache = (key, stars)
        return stars
    }
    /// Common names (or labelled names) of the catalog stars, by render index, for the sky labels.
    var skyStarNames: [Int: String] {
        if let cached = skyNameCache { return cached }
        var names: [Int: String] = [:]
        // Proper names only (Sirius, Polaris); designations like "28 Monocerotis" would clutter the sky.
        for star in namedStars where stars[star.index].commonName {
            names[star.index] = star.fields["common_name"].flatMap { $0.isEmpty ? nil : $0 } ?? star.name
        }
        skyNameCache = names
        return names
    }
    /// World names (homeworlds and colonies of the visible packs) by render index.
    var skyWorldNames: [Int: String] {
        var names: [Int: String] = [:]
        for (index, tag) in visibleWorldTags where tag.isProminent { names[index] = worldNames[index] }
        return names
    }
    func skyPoint(_ pick: SkyPick, projection: SkyProjection) -> CGPoint? {
        switch pick {
        case .star(let index): world.sky.first { $0.renderIndex == index }.flatMap { projection.project($0.direction) }
        case .nebula(let index): world.skyNebulae.first { $0.index == index }.flatMap { projection.project($0.direction) }
        }
    }
    func skyMarkerRadius(_ pick: SkyPick, projection: SkyProjection) -> Double {
        guard case .nebula(let index) = pick, let item = world.skyNebulae.first(where: { $0.index == index }) else { return 9 }
        return max(10, item.angularRadius * projection.pointsPerRadian)
    }
}

/// Card for a clicked background star or nebula: name, class, distances and magnitude from here.
struct SkyObjectCard: View {
    let model: AppModel
    let pick: SkyPick
    @State private var metadata: StarMetadata?

    var body: some View {
        let world = model.world
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.title3.bold())
                Spacer()
                Button { world.selectedSky = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
            }
            ProvenanceLabel(provenance: provenance)
            if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
            if case .nebula(let index) = pick {
                Text(NebulaNotes.text(for: model.nebulae[index], notes: model.nebulaNotes).text)
                    .font(.callout).lineLimit(8).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            ForEach(rows, id: \.0) { title, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized(title)).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.callout).textSelection(.enabled)
                }
            }
            HStack {
                switch pick {
                case .star(let index):
                    Button("Visa stjärnsystemet") { openSystem(index) }
                    Button("Visa i galaxen") { showInGalaxy(index) }
                case .nebula(let index):
                    Button("Visa i galaxen") {
                        world.level = .galaxy; world.displayed = .galaxy; world.fade = 0
                        model.focus(model.nebulae[index])
                    }
                }
            }.disabled(world.isTransitioning)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .task(id: pick) {
            metadata = nil
            if case .star(let index) = pick, index >= 0 { metadata = await model.details(index) }
        }
    }

    private var worldTag: StarPack.WorldTag? {
        guard case .star(let index) = pick else { return nil }
        return model.visibleWorldTags[index]
    }
    private var skyStar: SkyStar? {
        guard case .star(let index) = pick else { return nil }
        return model.world.sky.first { $0.renderIndex == index }
    }
    private var provenance: ObjectProvenance {
        switch pick {
        case .nebula: .modeled
        case .star: .catalog(source: metadata?.fields["source_type"])
        }
    }

    private var title: String {
        switch pick {
        case .nebula(let index): return model.nebulae[index].name
        case .star:
            return metadata?.name ?? String(localized: "Stjärna")
        }
    }
    private var subtitle: String? {
        switch pick {
        case .nebula(let index): return model.nebulae[index].type.title
        case .star:
            let spectral = metadata?.fields["spectral_class"].flatMap { $0.isEmpty ? nil : $0 }
            let parts = [spectral.map { String(localized: "Spektralklass \($0)") }, worldTag?.summary].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }
    private var rows: [(String, String)] {
        let world = model.world
        let here = world.currentSystem?.name ?? String(localized: "systemet")
        let ly = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
        let mag = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
        switch pick {
        case .nebula(let index):
            let nebula = model.nebulae[index]
            guard let item = world.skyNebulae.first(where: { $0.index == index }) else { return [] }
            let degrees = 2 * item.angularRadius * 180 / .pi
            return [(String(localized: "Avstånd från \(here)"), String(localized: "\(item.distanceLy.formatted(ly)) ljusår")),
                    ("Skenbar storlek härifrån", "\(degrees.formatted(.number.precision(.significantDigits(1...3))))°"),
                    ("Avstånd från Solen", String(localized: "\(nebula.distanceLy.formatted(ly)) ljusår"))]
        case .star(let index):
            guard let star = skyStar else { return [] }
            var rows = [(String(localized: "Avstånd från \(here)"), String(localized: "\(star.distanceLy.formatted(ly)) ljusår")),
                        ("Skenbar magnitud härifrån", "\(star.magnitude.formatted(mag)) mag")]
            let fromSun: Double? = model.stars.indices.contains(index) ? Double(model.stars[index].distance) : nil
            if let fromSun, !model.stars[index].isSun { rows.append(("Avstånd från Solen", String(localized: "\(fromSun.formatted(ly)) ljusår"))) }
            return rows
        }
    }
    private func openSystem(_ index: Int) {
        if index >= 0 { model.openSystem(renderIndex: index) }
    }
    private func showInGalaxy(_ index: Int) {
        model.showInGalaxy(renderIndex: index)
    }
}
