// The Mac half of coreai_check.py: the app's own encoder and scorer (compiled
// from ios/…/PlantIDEncoder.swift and IzzyKit) over tensors Python prepared.
//   check <asset> <model folder> <tensors f32> <reference embeddings f32>
import Foundation
import IzzyKit

// what PlantIDEncoder.swift uses of the app
nonisolated enum PlantIDFailure: Error { case model(String), prediction(String), damaged(String), noSpace(Int64) }
nonisolated enum PlantIDLoadLog {
    static func recordFailure(_ error: any Error, stage: String) { print("\(stage): \(error)") }
}
nonisolated enum PackStore {
    static func describe(_ error: any Error) -> String { "\((error as NSError).domain) \((error as NSError).code) [\(error)]" }
}

@main struct Check {
    static func floats(_ path: String) throws -> [Float] {
        try Data(contentsOf: URL(filePath: path)).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    static func main() async throws {
        let a = CommandLine.arguments, asset = URL(filePath: a[1])
        func ms(_ t: ContinuousClock.Instant) -> Int { Int(t.duration(to: .now) / .milliseconds(1)) }
        let c0 = ContinuousClock.now
        print("chip \(PlantIDEncoder.chip ?? "?"), asked in \(c0.duration(to: .now))")
        let scorer = try PlantIDModel(directory: URL(filePath: a[2]))
        var encoder: (any PlantEncoding)!
        await PlantIDEncoder.forget()
        for name in ["first load", "later load"] {
            let known = PlantIDEncoder.isPrepared(asset), t = ContinuousClock.now
            encoder = nil
            encoder = try await PlantIDEncoder.load(asset, manifest: asset.deletingLastPathComponent().appending(path: "manifest.json"))
            _ = try await encoder.embedding(PlantIDEncoder.blank)
            print("\(name): \(ms(t)) ms with a prediction (prepared before: \(known))")
        }
        let x = try floats(a[3]), want = try floats(a[4]), n = 3 * 224 * 224, d = 1024
        var cosines: [Float] = [], same = 0
        let hobart = GeoPoint(longitude: 147.33, latitude: -42.88)
        let t = ContinuousClock.now
        for i in 0 ..< x.count / n {
            let e = try await encoder.embedding(Array(x[i * n ..< (i + 1) * n]))
            let w = Array(want[i * d ..< (i + 1) * d])
            func dot(_ p: [Float], _ q: [Float]) -> Float { zip(p, q).reduce(0) { $0 + $1.0 * $1.1 } }
            cosines.append(dot(e, w) / (dot(e, e) * dot(w, w)).squareRoot())
            let mine = scorer.identify(embedding: e, location: hobart), theirs = scorer.identify(embedding: w, location: hobart)
            if mine.candidates[0].label == theirs.candidates[0].label { same += 1 }
        }
        let c = cosines.count
        print("\(c) photos in \(ms(t)) ms: cosine mean \(cosines.reduce(0, +) / Float(c)) min \(cosines.min()!); same first answer \(same)/\(c)")
        if cosines.min()! < 0.995 || same * 100 < c * 97 { print("FAILED"); exit(1) }
    }
}
