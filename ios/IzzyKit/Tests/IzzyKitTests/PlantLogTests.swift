import Foundation
import Testing
@testable import IzzyKit

@Suite struct PlantTagsTests {
    @Test func typedTagsAreCleanedSplitAndNotDoubled() {
        #expect(PlantTags.clean("  #wet   feet ") == "wet feet")
        #expect(PlantTags.clean(" # ") == nil)
        #expect(PlantTags.clean(String(repeating: "a", count: 90))?.count == PlantTags.limit)
        #expect(PlantTags.adding("red flowers, Wet Feet,,for clients", to: ["wet feet"]) == ["wet feet", "red flowers", "for clients"])
    }

    @Test func storedAsLines() {
        let tags = ["wet feet", "red, or pink"]
        #expect(PlantTags.parse(PlantTags.stored(tags)) == tags)
        #expect(PlantTags.parse("") == [])
    }

    @Test func inUseCountsAcrossSpellings() {
        let all = PlantTags.inUse([["alpine", "wet feet"], ["Alpine"], ["bog"]])
        #expect(all.map(\.tag) == ["alpine", "bog", "wet feet"])
        #expect(all.map(\.count) == [2, 1, 1])
    }
}

@Suite struct PlantDiaryTests {
    private struct Item { let n: Int; let date: Date; let area: String }

    @Test func groupsByDayNewestFirst() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Hobart")!
        func at(_ d: Int, _ h: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
        let days = PlantDiary.days([
            Item(n: 1, date: at(19, 0), area: "Mount Field"), Item(n: 2, date: at(6, 15), area: "Wellington Park"),
            Item(n: 3, date: at(19, 23), area: ""), Item(n: 4, date: at(6, 9), area: "Fern Tree"),
        ], date: \.date, area: \.area, calendar: calendar)
        #expect(days.map { $0.items.map(\.n) } == [[3, 1], [2, 4]])
        // a plant without a place doesn't blur the day's; two places do
        #expect(days.map(\.area) == ["Mount Field", nil])
    }

    @Test func searchMatchesWordStarts() {
        let fields = ["Telopea truncata", "Tasmanian waratah", "wet feet"]
        #expect(PlantDiary.matches("", fields: fields))
        #expect(PlantDiary.matches("telo WAR", fields: fields))
        #expect(!PlantDiary.matches("runcata", fields: fields))
        #expect(!PlantDiary.matches("telopea dry", fields: fields))
    }

    @Test func candidatesRoundTrip() {
        let list = [LoggedCandidate(name: "Telopea truncata", common: "tasmanian waratah", family: "Proteaceae", p: 0.96, key: "Telopea truncata"),
                    LoggedCandidate(name: "Orites revolutus", p: 0.01)]
        #expect(LoggedCandidate.decode(LoggedCandidate.encode(list)) == list)
        #expect(LoggedCandidate.decode("nonsense") == [])
    }
}

@Suite struct VectorTileTests {
    // a hand-built tile: layer "tasveg", a square with a hole and a square beside it
    private func varint(_ v: Int) -> [UInt8] {
        var v = UInt64(v), out: [UInt8] = []
        repeat { let b = UInt8(v & 0x7F); v >>= 7; out.append(v == 0 ? b : b | 0x80) } while v != 0
        return out
    }
    private func field(_ n: Int, _ body: [UInt8]) -> [UInt8] { varint(n << 3 | 2) + varint(body.count) + body }
    private func ring(_ points: [(Int, Int)], from start: inout (Int, Int)) -> [Int] {
        var out: [Int] = []
        for (i, p) in points.enumerated() {
            if i == 0 { out.append(1 << 3 | 1) }
            if i == 1 { out.append((points.count - 1) << 3 | 2) }
            for d in [p.0 - start.0, p.1 - start.1] { out.append(d << 1 ^ d >> 63) }
            start = p
        }
        return out + [1 << 3 | 7]
    }
    private func feature(_ rings: [[(Int, Int)]], value: Int) -> [UInt8] {
        var at = (0, 0)
        let geometry = rings.flatMap { ring($0, from: &at) }.flatMap(varint)
        return field(2, varint(0) + varint(value)) + varint(3 << 3) + varint(3) + field(4, geometry)
    }
    private var tile: Data {
        func square(_ a: Int, _ b: Int) -> [(Int, Int)] { [(a, a), (b, a), (b, b), (a, b)] }
        let layer = field(1, Array("tasveg".utf8))
            + field(2, feature([square(0, 2000), square(500, 1000).reversed()], value: 0))
            + field(2, feature([[(2000, 0), (4096, 0), (4096, 2000), (2000, 2000)]], value: 1))
            + field(3, Array("VEGCODE".utf8))
            + field(4, field(1, Array("DCO".utf8))) + field(4, field(1, Array("HHE".utf8)))
            + varint(5 << 3) + varint(4096)
        return Data(field(3, field(1, Array("other".utf8))) + field(3, layer))
    }

    @Test func findsThePolygonUnderAPoint() throws {
        func at(_ x: Double, _ y: Double) throws -> String? {
            try VectorTile.polygonValue("VEGCODE", layer: "tasveg", in: tile, x: x / 4096, y: y / 4096)
        }
        #expect(try at(100, 100) == "DCO")
        #expect(try at(3000, 1500) == "HHE")
        #expect(try at(750, 750) == nil)      // the hole
        #expect(try at(3000, 3000) == nil)    // nothing there
        #expect(try VectorTile.polygonValue("NAME", layer: "tasveg", in: tile, x: 0.01, y: 0.01) == nil)
        #expect(try VectorTile.polygonValue("VEGCODE", layer: "soils", in: tile, x: 0.01, y: 0.01) == nil)
    }

    @Test func aTruncatedTileThrows() {
        #expect(throws: VectorTile.DecodeError.self) {
            _ = try VectorTile.polygonValue("VEGCODE", layer: "tasveg", in: tile.prefix(tile.count - 5), x: 0.1, y: 0.1)
        }
    }

    @Test func tilePosition() {
        // Lake Dobson at z14 (the slippy-map formula)
        let p = VectorTile.position(longitude: 146.594, latitude: -42.684, zoom: 14)
        #expect(p.x == 14863 && p.y == 10344)
        #expect((0 ..< 1).contains(p.fx) && (0 ..< 1).contains(p.fy))
    }

    /// The bundled soils archive, through the real reader: Hobart's sheet.
    @Test func readsTheBundledSoilsArchive() throws {
        let reader = try PMTilesReader(url: TestData.data.root.appending(path: "soils.pmtiles"))
        let units = try TestData.data.soilUnits().units
        var hits = 0
        for i in 0 ..< 40 {
            let code = try reader.polygonValue("CODE", layer: "soils", longitude: 147.2 + Double(i % 8) * 0.03, latitude: -42.85 + Double(i / 8) * 0.03)
            if let code { hits += 1; #expect(units[code] != nil, "\(code)") }
        }
        #expect(hits > 15)
        #expect(try reader.polygonValue("CODE", layer: "soils", longitude: 145.9, latitude: -42.9) == nil)
    }
}

@Suite struct PlaceNameTests {
    @Test func namesRealSpots() async throws {
        let index = try await TestData.data.searchIndex()
        let shelf = index.placeName(longitude: 146.567, latitude: -42.671)
        #expect(shelf.name == "Tarn Shelf", "\(shelf)")
        #expect(!shelf.area.isEmpty)
        // open sea: neither a landmark nor a locality
        #expect(index.placeName(longitude: 143.9, latitude: -43.9) == PlaceName())
    }

    @Test func line() {
        #expect(PlaceName(name: "Tarn Shelf", area: "Mount Field").line == "Tarn Shelf, Mount Field")
        #expect(PlaceName(name: "Hobart", area: "Hobart").line == "Hobart")
        #expect(PlaceName().line == "")
    }

    /// Map labels: taxa italic, rank words and "sp." upright, nothing lost.
    @Test func mapLabelParts() {
        func parts(_ name: String) -> [String] { let p = BotanicalNames.mapParts(name); return [p.taxon, p.rank, p.epithet] }
        #expect(parts("Nothofagus gunnii") == ["Nothofagus gunnii", "", ""])
        #expect(parts("Eucalyptus sp.") == ["Eucalyptus", " sp.", ""])
        #expect(parts("Eucalyptus gunnii subsp. divaricata") == ["Eucalyptus gunnii", " subsp.", " divaricata"])
        #expect(parts("Eucalyptus × unialata") == ["Eucalyptus", " ×", " unialata"])
        #expect(parts("") == ["", "", ""])
    }
}
