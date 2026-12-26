import Foundation

/// Just enough of the Mapbox Vector Tile format to ask one question without
/// a map on screen: which polygon of a layer covers this point, and what
/// does its attribute say (the plant log: the TASVEG community where a
/// plant grew). Decodes only the layer asked for, and only the features'
/// tags and rings.
public enum VectorTile {
    public enum DecodeError: Error, Equatable { case truncated, badWireType(Int) }

    /// The string value of `key` on the first polygon of `layer` covering
    /// the point (`x`, `y`: 0…1 across and down the tile); nil when no
    /// polygon does, or it has no such attribute. `tile`: uncompressed bytes.
    public static func polygonValue(_ key: String, layer: String, in tile: Data, x: Double, y: Double) throws -> String? {
        let bytes = [UInt8](tile)
        var reader = Reader(bytes: bytes, at: 0, end: bytes.count)
        while let (field, wire) = try reader.tag() {
            guard field == 3, wire == 2 else { try reader.skip(wire); continue }
            var body = try reader.message()
            let parsed = try Layer(&body)
            guard parsed.name == layer else { continue }
            guard let keyIndex = parsed.keys.firstIndex(of: key) else { return nil }
            let px = x * Double(parsed.extent), py = y * Double(parsed.extent)
            for range in parsed.features {
                var f = Reader(bytes: bytes, at: range.lowerBound, end: range.upperBound)
                let feature = try Feature(&f)
                guard feature.type == 3, feature.covers(px, py) else { continue }
                var i = 0
                while i + 1 < feature.tags.count {
                    if feature.tags[i] == keyIndex, parsed.values.indices.contains(feature.tags[i + 1]) {
                        return parsed.values[feature.tags[i + 1]]
                    }
                    i += 2
                }
                return nil
            }
            return nil
        }
        return nil
    }

    /// The tile holding a WGS84 point at `zoom`, and where in it (0…1).
    public static func position(longitude: Double, latitude: Double, zoom: Int) -> (x: Int, y: Int, fx: Double, fy: Double) {
        let n = Double(1 << zoom)
        let phi = min(max(latitude, -85.05), 85.05) * .pi / 180
        let wx = min(max((longitude + 180) / 360 * n, 0), n - 1e-9)
        let wy = min(max((1 - log(tan(phi) + 1 / cos(phi)) / .pi) / 2 * n, 0), n - 1e-9)
        return (Int(wx), Int(wy), wx - wx.rounded(.down), wy - wy.rounded(.down))
    }

    // MARK: Protobuf

    struct Reader {
        let bytes: [UInt8]
        var at: Int
        let end: Int

        mutating func varint() throws -> UInt64 {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while at < end, shift < 64 {
                let b = bytes[at]
                at += 1
                value |= UInt64(b & 0x7F) << shift
                if b < 0x80 { return value }
                shift += 7
            }
            throw DecodeError.truncated
        }

        /// The next field number and wire type; nil at the end.
        mutating func tag() throws -> (field: Int, wire: Int)? {
            guard at < end else { return nil }
            let v = try varint()
            return (Int(truncatingIfNeeded: v >> 3), Int(v & 7))
        }

        /// A length-delimited field's byte range (and past it).
        mutating func range() throws -> Range<Int> {
            let n = try varint()
            guard n <= UInt64(end - at) else { throw DecodeError.truncated }
            let r = at ..< at + Int(n)
            at = r.upperBound
            return r
        }

        mutating func message() throws -> Reader {
            let r = try range()
            return Reader(bytes: bytes, at: r.lowerBound, end: r.upperBound)
        }

        mutating func string() throws -> String { String(decoding: bytes[try range()], as: UTF8.self) }

        mutating func packed() throws -> [Int] {
            var m = try message()
            var out: [Int] = []
            while m.at < m.end { out.append(Int(truncatingIfNeeded: try m.varint())) }
            return out
        }

        mutating func skip(_ wire: Int) throws {
            switch wire {
            case 0: _ = try varint()
            case 1: at += 8
            case 2: _ = try range()
            case 5: at += 4
            default: throw DecodeError.badWireType(wire)
            }
            guard at <= end else { throw DecodeError.truncated }
        }
    }

    struct Layer {
        var name = ""
        var keys: [String] = []
        /// String values; nil for the other types (their index still counts).
        var values: [String?] = []
        var features: [Range<Int>] = []
        var extent = 4096

        init(_ r: inout Reader) throws {
            while let (field, wire) = try r.tag() {
                switch (field, wire) {
                case (1, 2): name = try r.string()
                case (2, 2): features.append(try r.range())
                case (3, 2): keys.append(try r.string())
                case (4, 2):
                    var v = try r.message()
                    var text: String?
                    while let (f, w) = try v.tag() {
                        if f == 1, w == 2 { text = try v.string() } else { try v.skip(w) }
                    }
                    values.append(text)
                case (5, 0): extent = max(1, Int(truncatingIfNeeded: try r.varint()))
                default: try r.skip(wire)
                }
            }
        }
    }

    struct Feature {
        var tags: [Int] = []
        var type = 0
        var geometry: [Int] = []

        init(_ r: inout Reader) throws {
            while let (field, wire) = try r.tag() {
                switch (field, wire) {
                case (2, 2): tags = try r.packed()
                case (3, 0): type = Int(truncatingIfNeeded: try r.varint())
                case (4, 2): geometry = try r.packed()
                default: try r.skip(wire)
                }
            }
        }

        /// Even–odd over every ring: holes and parts need no telling apart.
        func covers(_ px: Double, _ py: Double) -> Bool {
            var inside = false
            var x = 0, y = 0, startX = 0, startY = 0, i = 0
            func crosses(_ ax: Int, _ ay: Int, _ bx: Int, _ by: Int) -> Bool {
                let ay = Double(ay), by = Double(by)
                guard (ay > py) != (by > py) else { return false }
                return px < (Double(bx) - Double(ax)) * (py - ay) / (by - ay) + Double(ax)
            }
            func zigzag(_ v: Int) -> Int { (v >> 1) ^ -(v & 1) }
            while i < geometry.count {
                let command = geometry[i] & 7, count = geometry[i] >> 3
                i += 1
                if command == 7 {
                    // (closing a ring leaves the cursor at its last point)
                    if crosses(x, y, startX, startY) { inside.toggle() }
                    continue
                }
                for _ in 0 ..< max(0, count) {
                    guard i + 1 < geometry.count else { return inside }
                    let nx = x &+ zigzag(geometry[i]), ny = y &+ zigzag(geometry[i + 1])
                    i += 2
                    if command == 1 {
                        startX = nx
                        startY = ny
                    } else if crosses(x, y, nx, ny) {
                        inside.toggle()
                    }
                    x = nx
                    y = ny
                }
            }
            return inside
        }
    }
}

public extension PMTilesReader {
    /// `VectorTile.polygonValue` at a WGS84 point, from the archive's finest
    /// tiles; nil outside its coverage. Synchronous file I/O.
    func polygonValue(_ key: String, layer: String, longitude: Double, latitude: Double) throws -> String? {
        let p = VectorTile.position(longitude: longitude, latitude: latitude, zoom: maxZoom)
        guard let raw = try tileData(z: maxZoom, x: p.x, y: p.y) else { return nil }
        let tile = try Self.decompress(raw, header.tileCompression)
        return try VectorTile.polygonValue(key, layer: layer, in: tile, x: p.fx, y: p.fy)
    }
}
