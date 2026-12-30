import Foundation
import Observation
import os

/// Core AI's last step on the device for a newly arrived (or, after an iOS
/// update, the same) model, while she does something else (Apple's advice:
/// never while someone waits for it), once per launch and model. After an app
/// update too: the app's folder has moved, and the prepared copy inside it may
/// not load any more (`PlantIDEncoder.loadNow` then prepares another).
@MainActor
@Observable
final class PlantIDPreparation {
    static let shared = PlantIDPreparation()
    /// Under way: Identify, Storage and the map's chip say "getting ready".
    private(set) var isRunning = false

    private init() {
        #if DEBUG
        // `-plantIDPreparing YES`: that state, for screenshots and tests
        isRunning = UserDefaults.standard.bool(forKey: "plantIDPreparing")
        #endif
    }

    private static var tried: Set<String> = []
    /// The attempt under way. Core AI can end the process instead of
    /// throwing: an attempt that never came back is not repeated at launch
    /// (the map must open), it is left to Identify.
    nonisolated private static let attemptKey = "plantIDPreparing"

    static func modelIsHere(_ dir: URL) {
        #if canImport(CoreAI)
        guard !PlantIDBenchmarkRunner.shared.running else { return }
        let key = key(dir)
        guard tried.insert(key).inserted else { return }
        Task.detached(priority: .utility) {
            let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "PlantID")
            let encoder = EncoderFiles.asset(in: dir)
            guard !PlantIDEncoder.isPrepared(encoder) || !EncoderPlace.hasLoaded(encoder) else { return }
            guard begin(key) else {
                logger.error("model not prepared ahead: the last attempt never came back")
                // not over an earlier reason: this comes back at every launch
                if PlantIDLoadLog.lastFailure() == nil {
                    PlantIDLoadLog.recordFailure(PlantIDFailure.model("the last attempt never came back"), stage: "preparing")
                }
                return
            }
            PlantIDEngine.loadsInFlight.withLock { $0 += 1 }
            await MainActor.run { shared.isRunning = true }
            defer {
                end()
                PlantIDEngine.loadsInFlight.withLock { $0 -= 1 }
            }
            let start = ContinuousClock.now
            do {
                _ = try await PlantIDEncoder.load(encoder, manifest: dir.appending(path: EncoderFiles.manifest))
                logger.info("model prepared ahead of Identify in \(start.duration(to: .now), privacy: .public)")
            } catch {
                // Identify tries again and says what is wrong
                logger.error("model not prepared: \(String(describing: error), privacy: .public)")
                PlantIDLoadLog.recordFailure(error, stage: "preparing")
            }
            await MainActor.run { shared.isRunning = false }
        }
        #endif
    }

    /// Identify is making a new prepared copy: the same "getting ready".
    static func renewing(_ on: Bool) { shared.isRunning = on }

    /// This model on this iOS: a new pack version can sit at the same path.
    private static func key(_ dir: URL) -> String {
        let v = try? dir.appending(path: EncoderFiles.manifest).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return "\(dir.path(percentEncoded: false)) \(v?.fileSize ?? 0) \(v?.contentModificationDate?.timeIntervalSince1970 ?? 0) \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    /// Notes the attempt; false: the same one was begun before and never ended.
    nonisolated static func begin(_ key: String, _ defaults: UserDefaults = .standard) -> Bool {
        guard defaults.string(forKey: attemptKey) != key else { return false }
        defaults.set(key, forKey: attemptKey)
        // the process may end at once: on disk first
        defaults.synchronize()
        return true
    }

    nonisolated static func end(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: attemptKey) }
}
