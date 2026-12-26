import Foundation

/// What a spot is called, from the bundled place names (© State of Tasmania).
public struct PlaceName: Sendable, Hashable {
    /// The nearest landmark ("Tarn Shelf"); empty when none is close.
    public var name: String
    /// The locality it lies in ("Mount Field"); empty when unknown.
    public var area: String

    public init(name: String = "", area: String = "") {
        self.name = name
        self.area = area
    }

    /// "Tarn Shelf, Mount Field"; one of them alone; "" for neither.
    public var line: String {
        [name, area == name ? "" : area].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

extension SearchIndex {
    /// Landmarks that say where one stood. Left out: roads and properties,
    /// streams (their point may be kilometres from the bank she is on) and
    /// whole reserves, ranges and municipalities.
    static let landmarkTypes: Set<String> = [
        "Hill", "Promontory", "Bay", "Water Body", "Mountain", "Island", "Plain", "Valley", "Beach", "Wetland", "Ridge",
        "Waterfall", "Reef", "Mountain Peak", "Pass", "Cave", "Cliff", "Slope", "Rock", "Lookout", "Spring", "Isthmus",
        "Shelf", "Arch", "Blowhole", "Dune", "Camping Ground", "Historic Site", "Recreational Park", "Town",
        "Unbounded Locality", "Suburb/Locality", "Reservoir", "Bend", "Rapid", "Saltpan", "Estuary",
    ]
    /// A landmark farther off than this doesn't name the spot.
    static let landmarkKm = 1.5
    /// The locality is read from the nearest named row up to here.
    static let areaKm = 10.0

    /// The landmark nearest to a point and the locality there (a scan of
    /// ~44k rows, a few ms; call it off the main actor).
    public func placeName(longitude: Double, latitude: Double) -> PlaceName {
        let landmark = types.map { Self.landmarkTypes.contains($0) }
        let kmLat = 111.2, kmLon = 111.32 * cos(latitude * .pi / 180)
        var best = (row: -1, d: Self.landmarkKm), near = (row: -1, d: Self.areaKm)
        for r in eName.indices {
            let dy = (Double(eLat5[r]) / 1e5 - latitude) * kmLat
            guard abs(dy) < near.d || abs(dy) < best.d else { continue }
            let dx = (Double(eLon5[r]) / 1e5 - longitude) * kmLon
            let d = (dx * dx + dy * dy).squareRoot()
            let p = Int(ePlace[r])
            if d < near.d, places.indices.contains(p), !places[p].isEmpty { near = (r, d) }
            let t = Int(eType[r])
            if d < best.d, landmark.indices.contains(t), landmark[t] { best = (r, d) }
        }
        return PlaceName(name: best.row >= 0 ? eName[best.row] : "",
                         area: near.row >= 0 ? places[Int(ePlace[near.row])] : "")
    }
}
