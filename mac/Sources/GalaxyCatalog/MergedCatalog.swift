import Foundation

/// The base catalogue plus any number of star packs, merged into one render list without duplicates.
///
/// Base stars keep their render indices (0..<base.count), so links into the base catalogue stay valid. Each pack
/// star that is not already present (same global id) is appended. Every star carries a layer mask in
/// `RenderStar.flags` (bit 0 = base, bit k = the k-th pack), so a layer can be hidden without losing stars that
/// another visible layer also contains.
public final class MergedCatalog: @unchecked Sendable {
    public static let maxPacks = 23

    public struct Layer: Sendable, Equatable {
        public let id: String
        public let title: String
        public let bit: Int
        /// Stars in the layer, and how many of those no earlier layer had.
        public let starCount: Int
        public let newStars: Int
        /// Nebulae in the layer.
        public let nebulaCount: Int

        public init(id: String, title: String, bit: Int, starCount: Int, newStars: Int, nebulaCount: Int = 0) {
            self.id = id; self.title = title; self.bit = bit
            self.starCount = starCount; self.newStars = newStars; self.nebulaCount = nebulaCount
        }
    }

    /// A nebula from the loaded packs with the layers that carry it (bit k = the k-th pack, as for stars).
    public struct MergedNebula: Sendable {
        public let nebula: StarPack.Nebula
        public var layers: UInt32
    }

    public let base: Catalog
    public let packs: [StarPack]
    public private(set) var stars: [RenderStar]
    public private(set) var layers: [Layer]
    /// Nebulae from all packs, once per id (the first pack's record wins), in load order.
    public private(set) var nebulae: [MergedNebula] = []
    private var nebulaIndex: [String: Int] = [:]
    /// Labelled pack stars (render index, pack) that the base catalogue does not name.
    public private(set) var namedPackStars: [Int] = []
    /// World-building fields by render index (the first pack that tags a star wins), with the tagging layer's bit.
    /// Tags also apply to stars of earlier layers, e.g. the Koïnon pack's Solen on the base catalogue's Sun.
    public private(set) var worldTags: [Int: (tag: StarPack.WorldTag, bit: Int)] = [:]
    /// Affiliation label colours from all loaded packs ("#rrggbb").
    public private(set) var affiliationColors: [String: String] = [:]
    private var gaiaIndex: [UInt64: Int32] = [:]
    private var otherIndex: [String: Int32] = [:]
    /// For appended stars: (owning pack, id), index = render index - base.count.
    private var appended: [(pack: Int, id: String)] = []

    public init(base: Catalog, packs: [StarPack]) throws {
        self.base = base
        self.packs = Array(packs.prefix(Self.maxPacks))
        let baseLayer = UInt32(1) << RenderStar.layerShift
        stars = base.stars.map { $0.with(flags: $0.flags | baseLayer) }
        layers = [Layer(id: "base", title: "Grundkatalog", bit: 0, starCount: base.stars.count, newStars: base.stars.count)]
        let ids = try base.allIds()
        gaiaIndex.reserveCapacity(ids.count)
        for (index, id) in ids.enumerated() { insert(id, Int32(index)) }
        for (offset, pack) in self.packs.enumerated() { try merge(pack, bit: offset + 1, packIndex: offset) }
        // An annotation may target a later pack; apply flags after every render ID is indexed.
        for pack in self.packs {
            for (id, flags) in try pack.metadataFlags() {
                if let index = lookup(id) { stars[index] = stars[index].with(flags: stars[index].flags | flags) }
            }
        }
    }

    private static func gaiaKey(_ id: String) -> UInt64? {
        id.hasPrefix("gaia-dr4-") ? UInt64(id.dropFirst(9)) : nil
    }

    private func lookup(_ id: String) -> Int? {
        if let key = Self.gaiaKey(id) { return gaiaIndex[key].map(Int.init) }
        return otherIndex[id].map(Int.init)
    }

    private func insert(_ id: String, _ index: Int32) {
        if let key = Self.gaiaKey(id) { gaiaIndex[key] = index } else if !id.isEmpty { otherIndex[id] = index }
    }

    private func merge(_ pack: StarPack, bit: Int, packIndex: Int) throws {
        let mask = UInt32(1) << (RenderStar.layerShift + UInt32(bit))
        var added = 0, count = 0
        let packStars = try pack.stars()
        let tags = try pack.worldTags()
        affiliationColors.merge(pack.affiliationColors) { first, _ in first }
        stars.reserveCapacity(stars.count + packStars.count)
        for star in packStars {
            count += 1
            let tag = tags[star.id]
            // Tagged stars are never removed by "Jämn täthet".
            let kept: UInt32 = tag == nil ? 0 : 16
            if let existing = lookup(star.id) {
                stars[existing] = stars[existing].with(flags: stars[existing].flags | mask | kept)
                if let tag, worldTags[existing] == nil { worldTags[existing] = (tag, bit) }
                continue
            }
            let index = stars.count
            // Flags: reliable distance, labelable + common name for named stars, then the layer.
            let flags = (star.reliable ? 1 : 0) | (star.named ? 6 : 0) | mask | kept
            stars.append(RenderStar(position: star.position, distance: star.distance, magnitude: star.magnitude,
                                    rgba: star.rgba, flags: flags, index: UInt32(index), extinction: star.extinction))
            insert(star.id, Int32(index))
            appended.append((packIndex, star.id))
            if star.named { namedPackStars.append(index) }
            if let tag { worldTags[index] = (tag, bit) }
            added += 1
        }
        let packNebulae = try pack.nebulae()
        for nebula in packNebulae {
            if let existing = nebulaIndex[nebula.id] {
                nebulae[existing].layers |= 1 << UInt32(bit)
            } else {
                nebulaIndex[nebula.id] = nebulae.count
                nebulae.append(MergedNebula(nebula: nebula, layers: 1 << UInt32(bit)))
            }
        }
        layers.append(Layer(id: pack.info.id, title: pack.info.title, bit: bit, starCount: count, newStars: added,
                            nebulaCount: packNebulae.count))
    }

    public func metadata(at index: Int) throws -> StarMetadata? {
        let metadata: StarMetadata?
        if index < base.stars.count {
            metadata = try base.metadata(at: index)
        } else {
            let slot = index - base.stars.count
            guard appended.indices.contains(slot) else { return nil }
            let (pack, id) = appended[slot]
            metadata = try packs[pack].metadata(id: id, index: index)
        }
        guard var result = metadata else { return nil }
        // First annotation wins, independently of which layer owns the render row.
        for pack in packs.reversed() { result = try pack.annotate(result) }
        return result
    }

    /// Titles of the layers a star belongs to (for the inspector).
    public func layerTitles(at index: Int) -> [String] {
        guard stars.indices.contains(index) else { return [] }
        let mask = stars[index].layers
        return layers.filter { mask & (1 << UInt32($0.bit)) != 0 }.map(\.title)
    }

    public func renderIndices(ids: [String]) -> [String: Int] {
        var result: [String: Int] = [:]
        for id in ids { if let index = lookup(id) { result[id] = index } }
        return result
    }

    /// Base results first, then pack matches; each star once. Only layers in `layers` are searched
    /// (bit 0 = base, bit k = the k-th pack), so hidden packs stay out of the results unless asked for.
    public func search(_ text: String, limit: Int = 20, layers: UInt32 = .max) throws -> [StarMetadata] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var results = layers & 1 != 0 ? try base.search(text, limit: limit).compactMap { try metadata(at: $0.index) } : []
        var seen = Set(results.map(\.index))
        for (offset, pack) in packs.enumerated() where results.count < limit && layers & (1 << UInt32(offset + 1)) != 0 {
            for id in try pack.search(text, limit: limit) {
                guard let index = lookup(id), seen.insert(index).inserted, let metadata = try metadata(at: index) else { continue }
                results.append(metadata)
                if results.count >= limit { break }
            }
        }
        return results
    }
}
