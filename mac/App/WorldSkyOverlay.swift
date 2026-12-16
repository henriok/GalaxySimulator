import SwiftUI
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
                if world.showSkyNames || model.koinonFilter.showsNames {
                    let names = world.showSkyNames ? model.skyStarNames : [:]
                    let koinon = model.koinonFilter.showsNames ? model.skyKoinonNames : [:]
                    let candidates = model.skyLabelCandidates(names: names, koinon: koinon)
                    for label in skyLabels(candidates: candidates, names: names, koinonNames: koinon, projection: projection) {
                        let color = label.koinon ? Color(red: 0.55, green: 0.85, blue: 1) : Color.white.opacity(0.75)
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
            }
        }
    }
}

extension AppModel {
    /// Named sky stars, brightest first, rebuilt only when the sky or the names change (not on every overlay tick).
    func skyLabelCandidates(names: [Int: String], koinon: [Int: String]) -> [SkyStar] {
        let key = SkyLabelKey(system: world.displayed.systemID, sky: world.sky.count, names: names.count,
                              koinon: koinon.count, koinonHash: koinon.keys.reduce(0, ^))
        if let cache = skyLabelCache, cache.key == key { return cache.stars }
        let stars = namedSkyStars(stars: world.sky, names: names, koinonNames: koinon)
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
    /// Koinon names: linked chart stars by render index, fictional ones by -1 - index.
    var skyKoinonNames: [Int: String] {
        var names: [Int: String] = [:]
        for (index, star) in koinon.enumerated() {
            guard koinonFilter.allNames || star.homeworld || star.colonyClass != nil else { continue }
            if let link = star.catalogLink { names[link.renderIndex] = star.name } else { names[-1 - index] = star.name }
        }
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
            if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
            Divider()
            ForEach(rows, id: \.0) { title, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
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

    private var koinonStar: KoinonStar? {
        guard case .star(let index) = pick else { return nil }
        if index < 0 { return model.koinon.indices.contains(-1 - index) ? model.koinon[-1 - index] : nil }
        return model.koinonByRenderIndex[index]
    }
    private var skyStar: SkyStar? {
        guard case .star(let index) = pick else { return nil }
        return model.world.sky.first { $0.renderIndex == index }
    }
    private var title: String {
        switch pick {
        case .nebula(let index): return model.nebulae[index].name
        case .star(let index):
            if index < 0 { return koinonStar?.name ?? "Stjärna" }
            return metadata.map { $0.fields["common_name"].flatMap { $0.isEmpty ? nil : $0 } ?? $0.name } ?? "Stjärna"
        }
    }
    private var subtitle: String? {
        switch pick {
        case .nebula(let index): return model.nebulae[index].type.title
        case .star:
            let spectral = metadata?.fields["spectral_class"].flatMap { $0.isEmpty ? nil : $0 } ?? koinonStar?.spectralClass
            let koinon = koinonStar.map { "Koïnon: \($0.name)" }
            let parts = [spectral.map { "Spektralklass \($0)" }, koinon].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }
    private var rows: [(String, String)] {
        let world = model.world
        let here = world.currentSystem?.name ?? "systemet"
        let ly = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
        let mag = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
        switch pick {
        case .nebula(let index):
            let nebula = model.nebulae[index]
            guard let item = world.skyNebulae.first(where: { $0.index == index }) else { return [] }
            let degrees = 2 * item.angularRadius * 180 / .pi
            return [("Avstånd från \(here)", "\(item.distanceLy.formatted(ly)) ljusår"),
                    ("Skenbar storlek härifrån", "\(degrees.formatted(.number.precision(.significantDigits(1...3))))°"),
                    ("Avstånd från Solen", "\(nebula.distanceLy.formatted(ly)) ljusår")]
        case .star(let index):
            guard let star = skyStar else { return [] }
            var rows = [("Avstånd från \(here)", "\(star.distanceLy.formatted(ly)) ljusår"),
                        ("Skenbar magnitud härifrån", "\(star.magnitude.formatted(mag)) mag")]
            let fromSun: Double? = index >= 0 ? (model.stars.indices.contains(index) ? Double(model.stars[index].distance) : nil)
                : koinonStar?.distanceLy
            if let fromSun, !(index >= 0 && model.stars[index].isSun) { rows.append(("Avstånd från Solen", "\(fromSun.formatted(ly)) ljusår")) }
            return rows
        }
    }
    private func openSystem(_ index: Int) {
        if index < 0, let star = koinonStar { model.openSystem(koinon: star) }
        else if index >= 0 { model.openSystem(renderIndex: index) }
    }
    private func showInGalaxy(_ index: Int) {
        if index < 0, let star = koinonStar { model.showInGalaxy(koinon: star) } else { model.showInGalaxy(renderIndex: index) }
    }
}

struct SkyLabelKey: Equatable { let system: String?; let sky: Int; let names: Int; let koinon: Int; let koinonHash: Int }
