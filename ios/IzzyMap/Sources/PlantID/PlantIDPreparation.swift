import Foundation
import os
import UIKit

/// Prepares a newly arrived model while she does something else (Apple's
/// advice: never while someone waits for it), once per launch and model.
/// On phones only: the iPad is for the maps (Izzy), and the prepared copy
/// is another 0.6 GB; Identify prepares it there if it is ever opened.
@MainActor
enum PlantIDPreparation {
    private static var tried: Set<String> = []
    /// The attempt under way. Core AI can end the process instead of
    /// throwing: an attempt that never came back is not repeated at launch
    /// (the map must open), it is left to Identify.
    nonisolated private static let attemptKey = "plantIDPreparing"

    static func modelIsHere(_ dir: URL) {
        guard UIDevice.current.userInterfaceIdiom == .phone, !PlantIDBenchmarkRunner.shared.running else { return }
        let key = key(dir)
        guard tried.insert(key).inserted else { return }
        Task.detached(priority: .utility) {
            let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "PlantID")
            let encoder = dir.appending(path: PlantIDFiles.encoder, directoryHint: .isDirectory)
            guard !PlantIDEncoder.isPrepared(encoder) else { return }
            guard begin(key) else {
                logger.error("model not prepared ahead: the last attempt never came back")
                return
            }
            PlantIDEngine.loadsInFlight.withLock { $0 += 1 }
            defer {
                end()
                PlantIDEngine.loadsInFlight.withLock { $0 -= 1 }
            }
            let start = ContinuousClock.now
            do {
                try await PlantIDEncoder.prepare(encoder, manifest: dir.appending(path: PlantIDFiles.pipeline))
                logger.info("model prepared ahead of Identify in \(start.duration(to: .now), privacy: .public)")
            } catch {
                // Identify tries again and says what is wrong
                logger.error("model not prepared: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// This model on this iOS: a new pack version can sit at the same path.
    private static func key(_ dir: URL) -> String {
        let program = dir.appending(path: PlantIDFiles.encoder).appending(path: PlantIDFiles.encoderProgram)
        let v = try? program.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return "\(v?.fileSize ?? 0) \(v?.contentModificationDate?.timeIntervalSince1970 ?? 0) \(ProcessInfo.processInfo.operatingSystemVersionString)"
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
