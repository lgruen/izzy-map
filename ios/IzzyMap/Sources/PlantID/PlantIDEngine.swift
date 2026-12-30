import Foundation
import IzzyKit
import os
import Synchronization

/// Where the identifier's files are.
nonisolated enum PlantIDSource: Sendable, Equatable {
    /// The `plantid` pack's folder (the scorer's tables) and this chip's
    /// encoder pack's.
    case files(URL, encoder: URL)
    #if DEBUG
    /// `-plantIDFake <species|genus|unsure>`: a synthetic scorer over real
    /// UN species and a fixed embedding (UI tests, screenshots).
    case fake(String)
    #endif
}

nonisolated enum PlantIDFailure: LocalizedError, Equatable {
    case missingFiles
    /// The pack's files are cut short (`PackVerification`): the store marks
    /// the pack unusable (reinstalling IzzyMap downloads it again).
    case damaged(String)
    /// Preparing the model for this device needs this many bytes free.
    case noSpace(Int64)
    case model(String)
    case prediction(String)

    /// What Identify says about a damaged model.
    static let incomplete = "Plant identification didn’t download correctly. Go to Layers, then Offline maps & storage, to see how to fix it."

    var errorDescription: String? {
        switch self {
        case .missingFiles, .damaged: Self.incomplete
        case let .noSpace(need):
            "Plant identification needs \(need.formatted(.byteCount(style: .file))) of free space to get ready. Free up some space, then try again."
        // why: in the log (`PlantIDSession`), not for her
        case .model: "Plant identification couldn’t start. Close IzzyMap, open it again, and try once more."
        case .prediction: "Something went wrong while looking at this photo. Try again."
        }
    }
}

/// Loads the scorer and encoder on demand and identifies photos, all off
/// the main thread. One per open Identify screen.
actor PlantIDEngine {
    let source: PlantIDSource
    private var scorer: PlantIDModel?
    private var encoder: (any PlantEncoding)?
    private var loading: Task<(PlantIDModel, any PlantEncoding), Error>?
    private var busy = 0
    /// Loads running anywhere in the app (the benchmark waits for none).
    nonisolated static let loadsInFlight = Mutex(0)
    nonisolated private static let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "PlantID")

    init(source: PlantIDSource) { self.source = source }

    var isLoaded: Bool { scorer != nil && encoder != nil }

    /// Loads everything (a no-op when loaded; joins a load in flight).
    @discardableResult
    func prepare() async throws -> (PlantIDModel, any PlantEncoding) {
        if let scorer, let encoder { return (scorer, encoder) }
        if let loading { return try await loading.value }
        let source = source
        let known = scorer
        // utility: the photo picker, the camera and framing come first (an
        // Identify that waits for the load raises its priority by awaiting)
        let task = Task.detached(priority: .utility) { () throws -> (PlantIDModel, any PlantEncoding) in
            Self.loadsInFlight.withLock { $0 += 1 }
            defer { Self.loadsInFlight.withLock { $0 -= 1 } }
            return try await Self.load(source, scorer: known)
        }
        loading = task
        do {
            let pair = try await task.value
            loading = nil
            scorer = pair.0
            encoder = pair.1
            return pair
        } catch {
            loading = nil
            Self.logger.error("load failed: \(String(describing: error), privacy: .public)")
            PlantIDLoadLog.recordFailure(error, stage: "loading")
            throw error
        }
    }

    /// Timed (the Diagnostics line): the scorer's files, the encoder's load,
    /// a first prediction (warm-up: the first one carries one-off setup
    /// costs that would otherwise land on her first Identify).
    private static func load(_ source: PlantIDSource, scorer known: PlantIDModel?) async throws -> (PlantIDModel, any PlantEncoding) {
        switch source {
        case let .files(dir, encoderDir):
            let start = ContinuousClock.now
            var mark = start
            var steps: [String] = []
            func step(_ name: String) {
                let now = ContinuousClock.now
                steps.append("\(name) \(Int(((now - mark) / .milliseconds(1)).rounded())) ms")
                mark = now
            }
            guard PlantIDModel.available(in: dir) else { throw PlantIDFailure.missingFiles }
            // complete files only: a model cut short (storage ran out
            // mid-download, yet the system said "downloaded") fails deep in
            // the scorer or Core AI with a baffling error — the store
            // marks the pack unusable instead (a few ms: sizes)
            for (pack, report) in [(Pack.plantid.rawValue, PackVerification.plantID(dir)),
                                   (encoderDir.lastPathComponent, PackVerification.encoder(encoderDir))] where report.isDamaged {
                Self.logger.error("plant ID files damaged: \(report.summary ?? "", privacy: .public)")
                NotificationCenter.default.post(name: PackVerification.damagedNotification, object: pack)
                throw PlantIDFailure.damaged(report.summary ?? "")
            }
            step("integrity")
            let scorer: PlantIDModel
            if let known { scorer = known } else {
                do { scorer = try PlantIDModel(directory: dir) } catch {
                    throw PlantIDFailure.model(error.localizedDescription)
                }
                step("scorer")
                let m = scorer.parameters
                Self.logger.info("model: \(scorer.labels.count) classes, T \(m.temperature), ladder \(m.ladder.species) / \(m.ladder.genus)")
            }
            let first = PlantIDLoadLog.isFirstLoad(encoderDir)
            let renewed = Mutex(false)
            defer { if renewed.withLock({ $0 }) { Task { @MainActor in PlantIDPreparation.renewing(false) } } }
            let encoder = try await PlantIDEncoder.load(EncoderFiles.asset(in: encoderDir), manifest: encoderDir.appending(path: EncoderFiles.manifest)) {
                renewed.withLock { $0 = true }
                await PlantIDPreparation.renewing(true)
            }
            // it works: a launch check that never came back no longer counts
            PlantIDPreparation.end()
            step("encoder load")
            do {
                _ = try await encoder.embedding(PlantIDEncoder.blank)
                step("warm-up prediction")
            } catch {
                // not fatal (iOS may refuse the hardware to an app just sent to
                // the background): identifying tries again
                Self.logger.error("warm-up failed: \(String(describing: error), privacy: .public)")
                step("warm-up FAILED")
            }
            let took = start.duration(to: .now)
            Self.logger.info("loaded in \(took, privacy: .public): \(steps.joined(separator: ", "), privacy: .public)")
            PlantIDLoadLog.record(took: took, steps: steps, first: first)
            Self.logger.info("memory after load: \(MemoryUse.line(), privacy: .public)")
            return (scorer, encoder)
        #if DEBUG
        case let .fake(mode):
            try await Task.sleep(for: .milliseconds(300))
            return try await PlantIDFake.make(mode)
        #endif
        }
    }

    /// The answer for one framed photo.
    func identify(_ image: RGBImage, location: GeoPoint?) async throws -> PlantIDResult {
        busy += 1
        defer { busy -= 1 }
        let (scorer, encoder) = try await prepare()
        let start = ContinuousClock.now
        let tensor = PlantIDPreprocess.tensor(image)
        let pre = start.duration(to: .now)
        let embedding: [Float]
        do { embedding = try await encoder.embedding(tensor) } catch let e as PlantIDFailure { throw e } catch {
            throw PlantIDFailure.prediction(error.localizedDescription)
        }
        guard embedding.count == scorer.dimension, embedding.allSatisfy(\.isFinite) else {
            throw PlantIDFailure.prediction("the model returned \(embedding.count) values")
        }
        let enc = start.duration(to: .now)
        let result = scorer.identify(embedding: embedding, location: location)
        Self.logger.info("identified: preprocess \(pre, privacy: .public), encoder \(enc - pre, privacy: .public), scoring \(start.duration(to: .now) - enc, privacy: .public)")
        return result
    }

    /// The scorer alone (labels for the UI), loading it if needed.
    func labels() async throws -> [PlantIDLabel] { try await prepare().0.labels }

    /// Lets go of the encoder (and the scorer unless `keepScorer`): a
    /// memory warning, or Identify closing. Not while a photo is running.
    func release(keepScorer: Bool = false) {
        guard busy == 0 else { return }
        loading?.cancel()
        loading = nil
        encoder = nil
        if !keepScorer { scorer = nil }
        Self.logger.info("released (scorer kept: \(keepScorer))")
    }
}
