import Foundation
import os

/// What the identifier's last load took (Diagnostics), and whether the next
/// one is a first: Core AI prepares a model for the device once per model
/// and iOS version, and keeps that.
nonisolated enum PlantIDLoadLog {
    private static let lastKey = "plantIDLastLoad", failureKey = "plantIDLastFailure"

    /// The system hasn't prepared the encoder in `folder` for this device yet.
    static func isFirstLoad(_ folder: URL) -> Bool {
        !PlantIDEncoder.isPrepared(EncoderFiles.asset(in: folder))
    }

    /// The app's own copy of the Core ML model (builds before 2026-12-27):
    /// 0.6 GB nothing reads any more. At launch, not at a load: the new
    /// pack's download may need the space first.
    static func removeOldModelCopy() {
        let old = URL.applicationSupportDirectory.appending(path: "PlantIDModel", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: old.path(percentEncoded: false)) else { return }
        try? FileManager.default.removeItem(at: old)
    }

    static func record(took: Duration, steps: [String], first: Bool) {
        let ms = Int((took / .milliseconds(1)).rounded())
        let line = "\(ms) ms · \(first ? "prepared for this device first" : "prepared earlier") · \(PlantIDEncoder.runtime)"
            + " (\(steps.joined(separator: ", "))) · \(Date.now.formatted(.iso8601))"
        UserDefaults.standard.set(line, forKey: lastKey)
    }

    /// Why a load, or preparing for one, failed: the system's own words, kept
    /// for Diagnostics (Identify only says that it couldn't start).
    static func recordFailure(_ error: any Error, stage: String, _ defaults: UserDefaults = .standard) {
        defaults.set("\(stage): \(String(describing: error)) · iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
            + " · \(Date.now.formatted(.iso8601))", forKey: failureKey)
    }

    static func lastFailure(_ defaults: UserDefaults = .standard) -> String? { defaults.string(forKey: failureKey) }

    /// The last completed load, as Diagnostics shows it.
    static var lastLine: String? { UserDefaults.standard.string(forKey: lastKey) }
}

/// Posted before the Diagnostics benchmark runs: an open Identify lets go
/// of its encoder (it reloads when she identifies).
@MainActor
enum PlantIDRelease {
    static let all = Notification.Name("PlantIDReleaseAll")
    static func releaseAll() { NotificationCenter.default.post(name: all, object: nil) }
}

/// The app's memory as the system counts it: footprint (dirty + compressed
/// pages — what jetsam judges) and resident (incl. clean mapped pages the
/// system can drop, such as mapped weights).
nonisolated enum MemoryUse {
    /// The footprint alone, in MB (nil: unknown).
    static func footprintMB() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : nil
    }

    static func line() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return "unknown" }
        func mb(_ b: UInt64) -> String { "\(b / 1_048_576) MB" }
        return "footprint \(mb(info.phys_footprint)) · resident \(mb(info.resident_size)) · compressed \(mb(info.compressed))"
    }
}
