import CoreLocation
import Foundation
import IzzyKit
import Observation
import os
import UIKit

/// One open Identify screen: photo → framing → result. Owns the engine,
/// which loads the model lazily (when the screen opens and the model is on
/// the device) and lets go of it when the screen closes or memory runs low.
@MainActor @Observable
final class PlantIDSession {
    enum Step: Equatable {
        case capture
        case framing
        case identifying
        case result
        case failed(String)
    }

    private(set) var step: Step = .capture
    private(set) var photo: PlantIDPhoto?
    /// The framed square, unit coordinates of the upright photo.
    var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    private(set) var place: PlantIDPlace = .none
    private(set) var placeResolved = false
    private(set) var result: PlantIDResult?
    /// The framed part as shown (her crop beside the candidates).
    private(set) var cropImage: UIImage?
    private(set) var labels: [PlantIDLabel] = []
    /// The model is being loaded (the first Identify waits for it).
    private(set) var preparing = false
    /// The system hasn't prepared the installed model for this device yet
    /// (a new model, or iOS was updated): that comes first.
    private(set) var firstLoad = false
    private(set) var prepareFailed: String?
    /// A photo that couldn't be read.
    var photoError: String?
    /// Whether the answer on screen is in the plant log (PlantLog/).
    var logState: PlantLogState = .none
    /// This photo's entry in the log, once it has one: the photo framed and
    /// identified again updates it instead of adding a second.
    var loggedID: UUID?
    @ObservationIgnored var keepTask: Task<PlantLogState, Never>?
    /// What the answer on screen was read with: a model arriving meanwhile
    /// brings another table.
    private(set) var resultLabels: [PlantIDLabel] = []
    private(set) var modelID: String?
    /// The device's fix behind `place`, when that is where she is now.
    var locatedFix: CLLocation? { locator.fix }
    /// Bumped per result, for the haptic.
    private(set) var resultCount = 0
    /// The system camera is up (full screen over Identify, whose views then
    /// disappear without Identify closing).
    @ObservationIgnored var cameraOpen = false

    @ObservationIgnored private var engine: PlantIDEngine?
    @ObservationIgnored private let locator = PlantIDLocator()
    @ObservationIgnored private var placeTask: Task<Void, Never>?
    @ObservationIgnored private var identifyTask: Task<Void, Never>?
    @ObservationIgnored private var memoryObserver: NSObjectProtocol?
    nonisolated private static let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "PlantID")

    @ObservationIgnored private var releaseObserver: NSObjectProtocol?

    private func observeMemory() {
        guard memoryObserver == nil else { return }
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.memoryWarning() }
        }
        // the Diagnostics benchmark (pushed inside Identify) measures alone
        releaseObserver = NotificationCenter.default.addObserver(
            forName: PlantIDRelease.all, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.memoryWarning() }
        }
    }

    // MARK: Model

    /// Where the identifier comes from now (nil: its packs aren't on this
    /// device yet, or its chip has none).
    static func source(packs: PackStore) -> PlantIDSource? {
        #if DEBUG
        let defaults = UserDefaults.standard
        if let fake = defaults.string(forKey: "plantIDFake"), !fake.isEmpty { return .fake(fake) }
        if let dir = defaults.string(forKey: "plantIDDir"), !dir.isEmpty {
            let tables = URL(filePath: dir, directoryHint: .isDirectory)
            // `<data>/packs/stage-plantid/plantid`
            return .files(tables, encoder: EncoderFiles.staged(in: tables.appending(path: "../../..").standardizedFileURL))
        }
        // a developer run with `-dataDir`: the pack as build_packs.py staged it
        if case let .debugDirectory(data) = packs.mode {
            let staged = PlantIDFiles.staged(in: data)
            if FileManager.default.fileExists(atPath: staged.appending(path: PlantIDFiles.head).path(percentEncoded: false)) {
                return .files(staged, encoder: EncoderFiles.staged(in: data))
            }
        }
        #endif
        guard let tables = packs.plantIDDirectory, let encoder = packs.encoderDirectory else { return nil }
        return .files(tables, encoder: encoder)
    }

    /// The model's source became known (or changed): start loading it in the
    /// background, so Identify is quick by the time she has framed.
    func use(_ source: PlantIDSource?) {
        observeMemory()
        if let engine, engine.source == source { return }
        // a new model (or none) mid-identify: that answer can't come — back
        // to the framed photo, where Identify waits for the new one
        identifyTask?.cancel()
        if step == .identifying { step = .framing }
        guard let source else { engine = nil; return }
        let engine = PlantIDEngine(source: source)
        self.engine = engine
        prepareFailed = nil
        preparing = true
        firstLoad = false
        if case let .files(_, encoder) = source {
            Task {
                let first = await Task.detached(priority: .userInitiated) { PlantIDLoadLog.isFirstLoad(encoder) }.value
                guard self.engine === engine, preparing else { return }
                firstLoad = first
            }
        }
        Task {
            do {
                try await engine.prepare()
                let labels = try await engine.labels()
                guard self.engine === engine else { return }
                self.labels = labels
                preparing = false
            } catch {
                guard self.engine === engine else { return }
                preparing = false
                prepareFailed = error.localizedDescription
            }
        }
    }

    var hasModel: Bool { engine != nil }

    /// Identify closed: the encoder is released (reloading is quick; the
    /// map gets its memory back).
    func close() {
        placeTask?.cancel()
        identifyTask?.cancel()
        if let engine { Task { await engine.release() } }
        engine = nil
        if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) }
        if let releaseObserver { NotificationCenter.default.removeObserver(releaseObserver) }
        memoryObserver = nil
        releaseObserver = nil
    }

    private func memoryWarning() {
        guard step != .identifying, let engine else { return }
        Self.logger.notice("memory warning: releasing the encoder")
        Task { await engine.release(keepScorer: true) }
    }

    // MARK: Steps

    func accept(_ photo: PlantIDPhoto) {
        self.photo = photo
        crop = Self.defaultCrop(aspect: photo.aspect)
        result = nil
        logState = .none
        loggedID = nil
        keepTask = nil
        encodeCapture(photo)
        step = .framing
        locate(photo)
    }

    /// The photo couldn't be had (picker error, unreadable file).
    func reject(_ message: String) {
        photoError = message
    }

    /// The largest centred square: what open_clip's centre crop would take.
    static func defaultCrop(aspect a: CGFloat) -> CGRect {
        a >= 1 ? CGRect(x: (1 - 1 / a) / 2, y: 0, width: 1 / a, height: 1)
            : CGRect(x: 0, y: (1 - a) / 2, width: 1, height: a)
    }

    private func locate(_ photo: PlantIDPhoto) {
        placeTask?.cancel()
        placeResolved = false
        #if DEBUG
        if let forced = PlantIDLocator.debugOverride {
            place = photo.location.map(PlantIDPlace.photo) ?? forced
            placeResolved = true
            return
        }
        #endif
        if let p = photo.location {
            place = .photo(p)
            placeResolved = true
            return
        }
        place = .none
        placeTask = Task {
            let p = await locator.current()
            guard !Task.isCancelled, self.photo?.display === photo.display else { return }
            place = p.map(PlantIDPlace.current) ?? .none
            placeResolved = true
        }
    }

    func retake() {
        identifyTask?.cancel()
        placeTask?.cancel()
        photo = nil
        result = nil
        cropImage = nil
        step = .capture
    }

    func reframe() {
        identifyTask?.cancel()
        result = nil
        step = .framing
    }

    func identify() {
        guard let photo, let engine, step != .identifying else { return }
        step = .identifying
        let crop = crop
        cropImage = photo.displayCrop(crop)
        identifyTask = Task {
            // the location has a few seconds' head start (framing); wait a
            // little more for a first fix, then go without
            let waitUntil = ContinuousClock.now + .seconds(4)
            while !placeResolved, ContinuousClock.now < waitUntil, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            let point = place.point
            do {
                let pixels = await Task.detached(priority: .userInitiated) { photo.pixels(in: crop) }.value
                let r = try await engine.identify(pixels, location: point)
                let labels = try await engine.labels()
                var id: String?
                if case let .files(dir, _) = engine.source {
                    id = await Task.detached(priority: .userInitiated) { PlantIDModelIdentity.load(dir)?.id }.value
                }
                guard !Task.isCancelled else { return }
                // the model changed meanwhile: its answer is dropped, the
                // photo stays framed for the new one
                guard self.engine === engine else { step = .framing; return }
                self.labels = labels
                resultLabels = labels
                modelID = id
                result = r
                // a new answer: not kept until she says so
                logState = .none
                resultCount += 1
                step = .result
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                guard self.engine === engine else { step = .framing; return }
                Self.logger.error("identify failed: \(String(describing: error), privacy: .public)")
                step = .failed(error.localizedDescription)
            }
        }
    }

    func label(_ i: Int) -> PlantIDLabel? {
        let table = result == nil ? labels : resultLabels
        return table.indices.contains(i) ? table[i] : nil
    }

    /// A camera shot is held as its encoded file, not as a decoded image
    /// (tens of MB beside the encoder), as soon as that is ready.
    private func encodeCapture(_ photo: PlantIDPhoto) {
        guard case let .camera(image, metadata, date, fix)? = photo.source else { return }
        let display = photo.display
        Task {
            let made = await Task.detached(priority: .utility) {
                try? PinPhotoPipeline.camera(image, metadata: metadata?.values, position: fix.map(PinPhotoPipeline.Position.init), date: date)
            }.value
            guard let made, self.photo?.display === display else { return }
            self.photo?.source = .captured(made, date: date, fix: fix)
        }
    }
}
