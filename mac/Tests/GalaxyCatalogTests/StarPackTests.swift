import XCTest
import Foundation
@testable import GalaxyCatalog

/// .gspack reading and merging several packs into the base catalogue without duplicates.
final class StarPackTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("StarPackTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: temporary) }

    /// Writes a pack with the galaxy-pack tool from a JSON star list.
    private func makePack(id: String, title: String, stars: [[String: Any]], info: [String: Any] = [:]) throws -> URL {
        let input = temporary.appendingPathComponent("\(id).json")
        let pack = ["id": id, "title": title, "summary": "Test", "version": "1"].merging(info) { first, _ in first }
        let body: [String: Any] = ["pack": pack, "stars": stars]
        try JSONSerialization.data(withJSONObject: body).write(to: input)
        let output = temporary.appendingPathComponent("\(id).gspack")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [repository.appendingPathComponent("tools/galaxy-pack/galaxy_pack.py").path, "create", input.path, "-o", output.path]
        process.standardOutput = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return output
    }

    func testMergeDeduplicatesAndTracksLayers() throws {
        let base = try Catalog(directory: repository.appendingPathComponent("mac/Catalog"))
        let ids = try base.allIds()
        let gaia = try XCTUnwrap(ids.firstIndex { $0.hasPrefix("gaia-dr4-") })
        let sharedId = String(ids[gaia].dropFirst("gaia-dr4-".count))
        // Pack A: one star already in the base, one new Gaia star and one fictional star.
        let a = try makePack(id: "pack-a", title: "A", stars: [
            ["id": "x", "gaia_dr4_id": sharedId, "ra_deg": 10, "dec_deg": 10, "distance_ly": 5, "apparent_magnitude": 9],
            ["id": "new", "gaia_dr4_id": "1234567890123", "ra_deg": 20, "dec_deg": -5, "distance_ly": 900, "apparent_magnitude": 12],
            ["id": "dream", "name": "Drömstjärnan", "x_ly": 10, "y_ly": 0, "z_ly": 0, "absolute_magnitude": 4],
        ])
        // Pack B overlaps A on the new Gaia star and adds one more.
        let b = try makePack(id: "pack-b", title: "B", stars: [
            ["id": "y", "gaia_dr4_id": "1234567890123", "ra_deg": 20, "dec_deg": -5, "distance_ly": 900, "apparent_magnitude": 12],
            ["id": "other", "gaia_dr4_id": "999999999999", "ra_deg": 1, "dec_deg": 1, "distance_ly": 2000],
        ])
        let packA = try StarPack(url: a), packB = try StarPack(url: b)
        XCTAssertEqual(packA.info.id, "pack-a")
        XCTAssertEqual(packA.info.starCount, 3)

        let merged = try MergedCatalog(base: base, packs: [packA, packB])
        XCTAssertEqual(merged.stars.count, base.stars.count + 3, "shared stars must not be added twice")
        XCTAssertEqual(merged.layers.map(\.newStars), [base.stars.count, 2, 1])
        // Base render indices are unchanged; the shared star now belongs to base and A.
        XCTAssertEqual(merged.stars[gaia].position, base.stars[gaia].position)
        XCTAssertEqual(merged.stars[gaia].layers, 0b011)
        let newIndex = try XCTUnwrap(merged.renderIndices(ids: ["gaia-dr4-1234567890123"]).values.first)
        XCTAssertEqual(merged.stars[newIndex].layers, 0b110, "in A and B")
        XCTAssertEqual(merged.layerTitles(at: newIndex), ["A", "B"])

        // Hiding A keeps the star visible through B; hiding both hides it.
        var filter = SceneLayerCheck(mask: 0b101)
        XCTAssertTrue(filter.visible(merged.stars[newIndex]))
        filter.mask = 0b001
        XCTAssertFalse(filter.visible(merged.stars[newIndex]))
        XCTAssertTrue(filter.visible(merged.stars[gaia]), "the shared base star stays with the base layer")

        // Metadata and search reach pack stars.
        let dream = try XCTUnwrap(merged.search("Drömstjärnan").first)
        XCTAssertEqual(dream.id, "pack-a:dream")
        XCTAssertEqual(dream.fields["layer"], "A")
        XCTAssertEqual(try merged.search("1234567890123").first?.id, "gaia-dr4-1234567890123")
        // An empty query must not list every pack star (LIKE '%%').
        XCTAssertTrue(try merged.search("").isEmpty)
        XCTAssertTrue(try merged.search("  ").isEmpty)
        // Only the given layers are searched: with pack A switched off its fictional star is not found.
        XCTAssertTrue(try merged.search("Drömstjärnan", layers: 0b101).isEmpty)
        XCTAssertEqual(try merged.search("Drömstjärnan", layers: 0b010).first?.id, "pack-a:dream")
        XCTAssertEqual(try merged.metadata(at: newIndex)?.fields["catalog_name"], "Gaia DR4 1234567890123")
        XCTAssertTrue(merged.namedPackStars.contains(dream.index))
    }

    /// World tags: a pack annotates the base catalogue's Sun (catalog_id) without adding a star, and tags its own stars.
    func testWorldTagsAnnotateBaseStars() throws {
        let base = try Catalog(directory: repository.appendingPathComponent("mac/Catalog"))
        let url = try makePack(id: "world", title: "Världen", stars: [
            ["id": "sol", "catalog_id": "sun", "name": "Solen", "x_ly": 0, "y_ly": 0, "z_ly": 0, "absolute_magnitude": 4.83,
             "affiliation": "Solborna", "homeworld": true, "description": "Hem"],
            ["id": "niva", "name": "Nyvärld", "x_ly": 40, "y_ly": 0, "z_ly": 0, "absolute_magnitude": 4,
             "affiliation": "Velari", "colony_class": "Outpost"],
            ["id": "plain", "name": "Vanlig", "x_ly": 0, "y_ly": 40, "z_ly": 0, "absolute_magnitude": 4],
        ], info: ["affiliation_colors": ["Velari": "#7fb2ff"]])
        let pack = try StarPack(url: url)
        XCTAssertEqual(pack.affiliationColors["Velari"], "#7fb2ff")
        XCTAssertEqual(Set(try pack.worldTags().keys), ["sun", "world:niva"])
        let merged = try MergedCatalog(base: base, packs: [pack])
        XCTAssertEqual(merged.stars.count, base.stars.count + 2, "the Sun is annotated, not duplicated")
        let sun = try XCTUnwrap(merged.renderIndices(ids: ["sun"])["sun"])
        let sunTag = try XCTUnwrap(merged.worldTags[sun])
        XCTAssertTrue(sunTag.tag.homeworld)
        XCTAssertEqual(sunTag.tag.affiliation, "Solborna")
        XCTAssertEqual(sunTag.bit, 1)
        XCTAssertEqual(merged.stars[sun].layers, 0b11, "the Sun is now in the base and the world layer")
        let niva = try XCTUnwrap(merged.renderIndices(ids: ["world:niva"])["world:niva"])
        XCTAssertEqual(merged.worldTags[niva]?.tag.colonyClass, "Outpost")
        XCTAssertNotEqual(merged.stars[niva].flags & 16, 0, "tagged stars survive density thinning")
        let plain = try XCTUnwrap(merged.renderIndices(ids: ["world:plain"])["world:plain"])
        XCTAssertNil(merged.worldTags[plain])
        XCTAssertEqual(merged.affiliationColors["Velari"], "#7fb2ff")
    }

    /// Writes a nebula-only pack with tools/galaxy-pack/nebulae.py from a small nebula catalogue.
    private func makeNebulaPack(id: String, nebulae: [[String: Any]]) throws -> URL {
        let input = temporary.appendingPathComponent("\(id)-nebulae.json")
        try JSONSerialization.data(withJSONObject: ["objects": nebulae]).write(to: input)
        let output = temporary.appendingPathComponent("\(id).gspack")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [repository.appendingPathComponent("tools/galaxy-pack/nebulae.py").path, input.path,
                             "-o", output.path, "--id", id, "--title", id.uppercased(), "--version", "1"]
        process.standardOutput = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return output
    }

    private func nebula(_ id: String, _ type: String, distance: Double) -> [String: Any] {
        ["id": id, "name": id.uppercased(), "type": type, "ra_deg": 10.0, "dec_deg": 5.0, "position_ly": [distance, 0, 0],
         "distance_ly": distance, "distance_err_ly": 10, "distance_source": "test", "distance_reliable": true,
         "size_ly": [4, 3, 2], "size_source": "test", "shell": type == "planetary", "seed": 123, "aliases": ["Alias \(id)"]]
    }

    func testNebulaPacksMergeByIdWithLayers() throws {
        let base = try Catalog(directory: repository.appendingPathComponent("mac/Catalog"))
        let near = try StarPack(url: makeNebulaPack(id: "neb-near", nebulae: [nebula("m42", "emission", distance: 1300),
                                                                              nebula("ngc7293", "planetary", distance: 650)]))
        let wide = try StarPack(url: makeNebulaPack(id: "neb-wide", nebulae: [nebula("m42", "emission", distance: 1300),
                                                                              nebula("m16", "emission", distance: 5700)]))
        XCTAssertEqual(near.info.starCount, 0)
        XCTAssertEqual(near.info.nebulaCount, 2)
        XCTAssertEqual(near.info.nebulaCounts, ["emission": 1, "planetary": 1])
        let first = try XCTUnwrap(near.nebulae().first { $0.id == "ngc7293" })
        XCTAssertTrue(first.shell)
        XCTAssertEqual(first.size, SIMD3(4, 3, 2))
        XCTAssertEqual(first.aliases, ["Alias ngc7293"])

        let merged = try MergedCatalog(base: base, packs: [near, wide])
        XCTAssertEqual(merged.stars.count, base.stars.count, "nebula-only packs add no stars")
        XCTAssertEqual(merged.nebulae.map(\.nebula.id), ["m42", "ngc7293", "m16"], "shared nebulae appear once")
        XCTAssertEqual(merged.nebulae.map(\.layers), [0b110, 0b010, 0b100])
        XCTAssertEqual(merged.layers.map(\.nebulaCount), [0, 2, 2])
    }

    func testSourceAnnotationsOverrideEarlierOwnersWithoutDuplicates() throws {
        let base = try Catalog(directory: repository.appendingPathComponent("mac/Catalog"))
        let earlier = try makePack(id: "earlier", title: "Earlier", stars: [
            ["id": "shared", "catalog_id": "gaia-dr4-1234567890123", "x_ly": 5, "y_ly": 0, "z_ly": 0]
        ])
        let url = try makePack(id: "annotations", title: "Annotations", stars: [
            ["id": "other", "x_ly": 10, "y_ly": 0, "z_ly": 0]
        ])
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", """
            import sqlite3, json, sys
            db = sqlite3.connect(sys.argv[1])
            db.execute('CREATE TABLE star_metadata (star_id TEXT PRIMARY KEY, fields_json TEXT NOT NULL, render_flags INTEGER NOT NULL)')
            db.execute('CREATE TABLE metadata_aliases (star_id TEXT, alias TEXT, priority INTEGER)')
            for sid in ('sun', 'gaia-dr4-1234567890123'):
                fields = dict(id=sid, common_name='Source name', apparent_mag_niva=5.125,
                              visible_from='niva', mass_source='original', parallax_mas=None)
                db.execute('INSERT INTO star_metadata VALUES (?,?,?)', (sid, json.dumps(fields), 16))
                db.execute('INSERT INTO metadata_aliases VALUES (?,?,?)', (sid, 'Preserved alias', 2))
            db.commit()
            """, url.path]
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let annotation = try StarPack(url: url)
        let merged = try MergedCatalog(base: base, packs: [StarPack(url: earlier), annotation])
        XCTAssertEqual(merged.stars.count, base.stars.count + 2)
        for id in ["sun", "gaia-dr4-1234567890123"] {
            let index = try XCTUnwrap(merged.renderIndices(ids: [id])[id])
            let metadata = try XCTUnwrap(merged.metadata(at: index))
            XCTAssertEqual(metadata.fields["mass_source"], "original")
            XCTAssertEqual(metadata.fields["apparent_mag_niva"], "5.125")
            XCTAssertNil(metadata.fields["parallax_mas"], "source null removes earlier inferred values")
            XCTAssertTrue(metadata.aliases.contains("Preserved alias"))
            XCTAssertEqual(metadata.visibleFromDescription, "Niva (5.1 mag)")
            XCTAssertTrue(merged.stars[index].alwaysKept)
        }
        XCTAssertEqual(Set(try merged.search("Preserved alias").map(\.id)), ["sun", "gaia-dr4-1234567890123"])
        XCTAssertEqual(Set(try merged.search("Source name").map(\.id)), ["sun", "gaia-dr4-1234567890123"])
        XCTAssertTrue(try merged.search("Preserved alias", layers: 0b011).isEmpty)
        XCTAssertTrue(try merged.search("%Source name").isEmpty, "SQL wildcards must be literal in annotation search")
        XCTAssertEqual(try merged.search("Solen").first?.fields["mass_source"], "original")
        // Flags also survive when the annotated star is supplied by a later pack.
        let reversed = try MergedCatalog(base: base, packs: [annotation, StarPack(url: earlier)])
        let index = try XCTUnwrap(reversed.renderIndices(ids: ["gaia-dr4-1234567890123"]).values.first)
        XCTAssertTrue(reversed.stars[index].alwaysKept)
        XCTAssertEqual(reversed.stars[index].position, SIMD3(5, 0, 0))
    }

    func testRejectsOtherFiles() throws {
        let file = temporary.appendingPathComponent("bad.gspack")
        try Data("not a pack".utf8).write(to: file)
        XCTAssertThrowsError(try StarPack(url: file))
    }

    func testLibraryInstallReplacesOlderVersion() throws {
        let library = StarLibrary(root: temporary.appendingPathComponent("lib"))
        let pack = try makePack(id: "lib-pack", title: "L", stars: [["id": "s", "x_ly": 1, "y_ly": 2, "z_ly": 3]])
        let installed = try library.install(pack)
        XCTAssertEqual(library.installed()["lib-pack"]?.lastPathComponent, installed.lastPathComponent)
        try library.install(pack)
        XCTAssertEqual(library.installed().count, 1)
        try library.remove(id: "lib-pack")
        XCTAssertTrue(library.installed().isEmpty)
    }
}

/// Mirror of the layer rule in SceneFilter.includes and Stars.metal.
private struct SceneLayerCheck {
    var mask: UInt32
    func visible(_ star: RenderStar) -> Bool { star.layers == 0 || star.layers & mask != 0 }
}
