import XCTest
@testable import GalaxyCatalog

final class StarNamesTests: XCTestCase {
    private func name(proper: String? = nil, pack: String? = nil, designation: String? = nil,
                      catalog: String? = "Gaia DR4 5480006192386819456", _ aliases: [String]) -> String {
        StarNames.display(properName: proper, packName: pack, designation: designation, catalogName: catalog,
                          aliases: aliases, id: "gaia-dr4-5480006192386819456")
    }

    func testOrder() {
        let all = ["Gaia DR4 5480006192386819456", "TIC 1", "2MASS J1", "SAO  1", "GJ 411", "HIP 54035", "HD  95735",
                   "HR  1084", "*  61 Cyg", "* eps Eri"]
        XCTAssertEqual(name(proper: "Ran", pack: "Niva", all), "Ran")
        XCTAssertEqual(name(pack: "Niva", all), "Niva")
        XCTAssertEqual(name(all), "ε Eri")
        XCTAssertEqual(name(Array(all.dropLast())), "61 Cyg")
        XCTAssertEqual(name(Array(all.dropLast(2))), "HR 1084")
        XCTAssertEqual(name(Array(all.dropLast(3))), "HD 95735")
        XCTAssertEqual(name(Array(all.dropLast(4))), "HIP 54035")
        XCTAssertEqual(name(Array(all.dropLast(5))), "GJ 411")
        XCTAssertEqual(name(Array(all.dropLast(6))), "SAO 1")
        XCTAssertEqual(name(Array(all.dropLast(7))), "2MASS J1")
        XCTAssertEqual(name(["TIC 1"]), "Gaia DR4 5480006192386819456")
        XCTAssertEqual(name(catalog: nil, []), "gaia-dr4-5480006192386819456")
    }

    func testBayerForms() {
        XCTAssertEqual(name(["* alf Cen A"]), "α Cen A")
        XCTAssertEqual(name(["* alf02 Cap"]), "α² Cap")
        XCTAssertEqual(name(["* mu. Cas"]), "μ Cas")
        XCTAssertEqual(name(["*   1 And", "* bet Per"]), "β Per")
        // The catalog's spelled-out designation is used only when no SIMBAD Bayer/Flamsteed alias exists.
        XCTAssertEqual(name(designation: "61 Cygni A", ["HIP 104214"]), "61 Cygni A")
    }
}
