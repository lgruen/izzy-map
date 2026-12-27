import Foundation
import IzzyKit
import os
#if canImport(CoreAI)
import CoreAI
#endif

/// Turns the 1 × 3 × 224 × 224 input into the 1024-value embedding.
nonisolated protocol PlantEncoding: Sendable {
    func embedding(_ tensor: [Float]) async throws -> [Float]
}

/// The image encoder (BioCLIP 2.5, 8-bit weights) as Core AI runs it, on
/// the GPU (pipeline/plantid/export_coreai.py).
///
/// Why not Core ML on the Neural Engine, as before 2026-12-27: that compiles
/// the whole network for the chip (Leo saw minutes on the iPhone 16e) and
/// Core ML caches the result under the model folder's PATH, so it could be compiled
/// again for the same model. On the GPU only small programs are compiled,
/// and Core AI's cache goes by the model's content: the pack's own file is
/// loaded in place, wherever iOS puts it. (M4: 3 s the first time, 0.35 s
/// after; the Neural Engine 8 s with Core ML, 26 s with Core AI.)
///
/// Core AI doesn't exist in the simulator: there `load` says so, and
/// `-plantIDFake` stands in.
nonisolated enum PlantIDEncoder {
    /// Diagnostics' name for how the encoder runs.
    static let runtime = "Core AI, GPU"

    /// An all-zero input (the warm-up prediction).
    static let blank = [Float](repeating: 0, count: 3 * PlantIDPreprocess.size * PlantIDPreprocess.size)

    /// Preparing writes a copy as large as the model to disk. When that runs
    /// out of space Core AI ends the PROCESS instead of throwing (seen on
    /// macOS 27.3), so a first load asks for the room beforehand.
    static func shortfall(modelBytes: Int64, free: Int64?) -> Int64? {
        let need = modelBytes + 250_000_000
        guard let free, free < need else { return nil }
        return need
    }

    /// Before a first load: room for the prepared copy, and the model's
    /// bytes as its manifest records them. A damaged model of the right size
    /// also ends the process (sizes are checked before every load; reading
    /// 0.6 GB is worth it only here).
    static func checkBeforePreparing(_ url: URL, manifest: URL) throws {
        // what is really free, not "for important usage": nothing promises
        // that the system purges in time for these writes
        let free = (try? URL(filePath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
        if let need = shortfall(modelBytes: folderBytes(url), free: free) { throw PlantIDFailure.noSpace(need) }
        guard PackIntegrity.encoderMatchesRecord(url, manifest: manifest) == true else {
            throw PlantIDFailure.damaged("the encoder isn't what the pack records")
        }
    }

    private static func folderBytes(_ url: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    #if canImport(CoreAI)
    private static let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "PlantID")

    /// The portable model on the GPU; one compiled for this chip
    /// (`PlantIDPrecompiled`) runs on the Neural Engine, which takes the
    /// default options.
    private static func options(_ url: URL) -> SpecializationOptions {
        url.pathExtension == "aimodelc" ? .default : SpecializationOptions(preferredComputeUnitKind: .gpu)
    }

    /// Core AI's name for this device's chip.
    static var architecture: String? { AIModel.deviceArchitectureName }

    /// The system holds this model ready for this device (else the next load
    /// prepares it first: a new model, or iOS was updated).
    static func isPrepared(_ url: URL) -> Bool {
        (try? AIModelCache.default.model(for: url, options: options(url))) != nil
    }

    /// Prepares the model for this device unless that is done. `manifest`:
    /// the file recording its hashes.
    static func prepare(_ url: URL, manifest: URL) async throws {
        try await Turn.shared.take { try await prepareNow(url, manifest: manifest) }
    }

    private static func prepareNow(_ url: URL, manifest: URL) async throws {
        guard !isPrepared(url) else { return }
        // `.persistent`: iOS never purges it for space, so Identify can't
        // lose its model in the field. An earlier model's copy (~0.6 GB)
        // therefore goes before this one is made
        forgetNow()
        try checkBeforePreparing(url, manifest: manifest)
        _ = try await AIModel.specialize(contentsOf: url, options: options(url), cache: .default, cachePolicy: .persistent)
    }

    /// Preparing, loading and forgetting take turns: a `deleteAll` between
    /// preparing and loading would make the load prepare again, unchecked.
    private actor Turn {
        static let shared = Turn()
        private var last: Task<Void, Never>?

        func take<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
            let before = last
            let task = Task.detached(priority: Task.currentPriority) {
                await before?.value
                return try await work()
            }
            last = Task.detached { _ = try? await task.value }
            return try await task.value
        }
    }

    static func load(_ url: URL, manifest: URL) async throws -> any PlantEncoding {
        try await Turn.shared.take { try await loadNow(url, manifest: manifest) }
    }

    private static func loadNow(_ url: URL, manifest: URL) async throws -> any PlantEncoding {
        do {
            try await prepareNow(url, manifest: manifest)
            let model = try await AIModel(contentsOf: url, options: options(url))
            guard let name = model.functionNames.first, let function = try model.loadFunction(named: name) else {
                throw PlantIDFailure.model("no function in the encoder")
            }
            return Encoder(function: function)
        } catch let e as PlantIDFailure { throw e } catch {
            throw PlantIDFailure.model(error.localizedDescription)
        }
    }

    /// Forgets what the system prepared (Diagnostics' benchmark: the next
    /// load is a first one).
    static func forget() async {
        try? await Turn.shared.take { forgetNow() }
    }

    private static func forgetNow() {
        do { try AIModelCache.default.deleteAll() } catch {
            logger.error("prepared models not deleted: \(String(describing: error), privacy: .public)")
        }
    }

    private struct Encoder: PlantEncoding {
        let function: InferenceFunction

        func embedding(_ tensor: [Float]) async throws -> [Float] {
            let side = PlantIDPreprocess.size
            let input = NDArray(scalars: tensor.lazy.map { Float16($0) }, shape: [1, 3, side, side])
            var outputs = try await function.run(inputs: ["pixel_values": input])
            guard let out = outputs.remove("embedding")?.ndArray else {
                throw PlantIDFailure.prediction("no embedding output")
            }
            return out.view(as: Float16.self).withUnsafePointer { p, shape, _ in
                var count = 1
                for i in shape.indices { count *= shape[i] }
                return UnsafeBufferPointer(start: p, count: count).map(Float.init)
            }
        }
    }
    #else
    static var architecture: String? { nil }
    static func isPrepared(_ url: URL) -> Bool { true }
    static func prepare(_ url: URL, manifest: URL) async throws {}
    static func load(_ url: URL, manifest: URL) async throws -> any PlantEncoding {
        throw PlantIDFailure.model("the simulator can’t run it")
    }
    static func forget() async {}
    #endif
}
