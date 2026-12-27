import BackgroundAssets
import Foundation
import Synchronization
import System
import os

/// What `PackStore` needs from Background Assets — the real
/// `AssetPackManager` (`ApplePackSystem`), or a fake (`FakePackSystem`: unit
/// tests, and the DEBUG `-fakePacks` store the UI tests and screenshots use).
/// Packs are named by ID: `AssetPack` values can't be made outside the
/// framework, and the store never needs one.
nonisolated protocol PackSystem: PackFileSource, AnyObject {
    /// The app's own clones of the packs' files (nil: a fake that serves a
    /// folder in place).
    var files: PackFiles? { get }
    /// Every download event, for every pack (one subscriber: the store).
    func events() async -> AsyncStream<PackSystemEvent>
    /// The server's packs (iOS 27 `manifest`).
    func manifest() async throws -> [PackManifestEntry]
    /// `checkForUpdates`: the server's latest information, unconditionally.
    func checkForUpdates() async throws -> (updating: Set<String>, removed: Set<String>)
    /// `ensureLocalAvailability`: schedules the download if the pack isn't
    /// local, returns once it is (throws otherwise).
    func ensureLocalAvailability(_ id: String) async throws
    /// The same for the LATEST version of a pack that is here in an older
    /// one; returns once that is.
    func update(_ id: String) async throws
    func remove(_ id: String) async throws
    /// `localStatus` (no server round trip).
    func localStatus(_ id: String) async -> PackSystemStatus
    /// Which packs are local and where each file is NOW (`PackFiles`) —
    /// synchronous file-system work: call it off the main thread.
    func resolve() -> PackResolution
}

/// One status event of the system's downloads.
nonisolated struct PackSystemEvent: Sendable {
    nonisolated enum Kind: Sendable {
        case began, paused, finished
        case downloading(Double)
        case failed(any Error)
    }
    let id: String
    let kind: Kind
}

nonisolated struct PackManifestEntry: Sendable, Equatable {
    let id: String
    let version: Int
    let downloadSize: Int
}

/// The system's local view of one pack (`AssetPack.Status`, the flags
/// the store acts on, plus the raw value for Diagnostics).
nonisolated struct PackSystemStatus: Sendable, Equatable {
    var downloading = false
    var downloaded = false
    /// The version here isn't the server's latest.
    var outOfDate = false
    var raw: UInt = 0
}

/// What `PackSystem.resolve()` found.
nonisolated struct PackResolution: Sendable {
    var location: DataLocation
    /// On the device with every file readable.
    var installed: Set<Pack>
    /// The system says it's on the device (`assetPackIsAvailableLocally`).
    var systemLocal: Set<Pack>
    var plantID: URL?
    /// Local, but an older version of the pack (plant ID's v1 model, from
    /// before the v2 files existed): the system updates it by itself.
    var outdated: Set<Pack> = []
    /// The folder holding each installed pack's other files (plant ID,
    /// reference photos) — what the integrity check reads.
    var folders: [Pack: URL] = [:]
    /// Local, but no way to its files works (`PackFiles`).
    var blocked: Set<Pack> = []
    /// Local, and only a plain copy is left to try (`PackFiles.copy`).
    var needsCopy: Set<Pack> = []
    /// The same, with this many bytes too few free for the copy.
    var noSpace: [Pack: Int64] = [:]
    /// The reference photos, when their index opens.
    var refPhotos: RefPhotoSource?
    /// How each local pack was reached (Diagnostics, Storage).
    var access: [Pack: PackAccess] = [:]
    /// How long each local pack's lookup took (Diagnostics: a slow launch).
    var took: [Pack: Duration] = [:]
}

// MARK: - The real manager

/// `AssetPackManager.shared`. Constructing this touches nothing: the
/// manager connects to its helper service on first use (0.2–0.27 s), so the
/// store calls in off the main thread.
nonisolated final class ApplePackSystem: PackSystem {
    /// The catalogue's packs by ID (`ensureLocalAvailability` takes the value).
    private let known = Mutex<[String: AssetPack]>([:])
    private static let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "Packs")

    func events() async -> AsyncStream<PackSystemEvent> {
        let updates = await AssetPackManager.shared.statusUpdates
        return AsyncStream { continuation in
            let task = Task {
                for await update in updates {
                    switch update {
                    case let .began(p): continuation.yield(.init(id: p.id, kind: .began))
                    case let .paused(p): continuation.yield(.init(id: p.id, kind: .paused))
                    case let .downloading(p, progress): continuation.yield(.init(id: p.id, kind: .downloading(progress.fractionCompleted)))
                    case let .finished(p): continuation.yield(.init(id: p.id, kind: .finished))
                    case let .failed(p, error): continuation.yield(.init(id: p.id, kind: .failed(error)))
                    @unknown default: break
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func manifest() async throws -> [PackManifestEntry] {
        let packs = try await AssetPackManager.shared.manifest.assetPacks
        known.withLock { map in for p in packs { map[p.id] = p } }
        return packs.map { PackManifestEntry(id: $0.id, version: $0.version, downloadSize: $0.downloadSize) }
    }

    func checkForUpdates() async throws -> (updating: Set<String>, removed: Set<String>) {
        let (updating, removed) = try await AssetPackManager.shared.checkForUpdates()
        known.withLock { $0 = [:] }
        return (updating, removed)
    }

    func ensureLocalAvailability(_ id: String) async throws { try await ensure(id, latest: false) }

    func update(_ id: String) async throws { try await ensure(id, latest: true) }

    private func ensure(_ id: String, latest: Bool) async throws {
        let assetPack: AssetPack
        if let cached = known.withLock({ $0[id] }) {
            assetPack = cached
        } else {
            guard let found = try await AssetPackManager.shared.manifest.assetPack(withID: id) else {
                throw ManagedBackgroundAssetsError.assetPackNotFound(withID: id)
            }
            known.withLock { $0[id] = found }
            assetPack = found
        }
        try await AssetPackManager.shared.ensureLocalAvailability(of: assetPack, requireLatestVersion: latest)
    }

    func remove(_ id: String) async throws {
        try await AssetPackManager.shared.remove(assetPackWithID: id)
    }

    func localStatus(_ id: String) async -> PackSystemStatus {
        let s = await AssetPackManager.shared.localStatus(ofAssetPackWithID: id)
        return PackSystemStatus(downloading: s.contains(.downloading), downloaded: s.contains(.downloaded),
                                outOfDate: s.contains(.outOfDate), raw: UInt(s.rawValue))
    }

    // MARK: Files

    let files: PackFiles? = PackFiles()

    func resolve() -> PackResolution { files!.resolve(self) }

    func isLocal(_ pack: Pack) -> Bool { AssetPackManager.shared.assetPackIsAvailableLocally(withID: pack.rawValue) }

    func localVersion(_ pack: Pack) -> Int? {
        guard #available(iOS 27.2, *) else { return nil }
        return try? AssetPackManager.shared.localVersion(ofAssetPackWithID: pack.rawValue)
    }

    func open(_ path: String, in pack: Pack) throws -> Int32 {
        do {
            return try AssetPackManager.shared.descriptor(for: FilePath(path), searchingInAssetPackWithID: pack.rawValue).rawValue
        } catch ManagedBackgroundAssetsError.fileNotFound {
            throw PackFileError.notFound(path)
        }
    }

    func url(for path: String) throws -> URL { try AssetPackManager.shared.url(for: FilePath(path)) }
}

#if DEBUG
// MARK: - The fake

/// A scriptable stand-in for Background Assets: the DEBUG `-fakePacks`
/// store (a request "downloads" over `seconds`) and the unit tests (per-pack
/// scripts: failures, hangs, out-of-band completion; it records how many
/// requests were in flight at once).
nonisolated final class FakePackSystem: PackSystem {
    nonisolated struct Script: Sendable {
        /// Errors the next requests throw, in order (then it downloads).
        var failures: [any Error] = []
        /// The next this many requests never return by themselves
        /// (`finish`/`fail` end them).
        var hangs = 0
        /// A hanging request leaves nothing downloading in the system (a
        /// lost request: local status []).
        var silent = false
        /// `remove` doesn't make a hanging request return (it never does).
        var ignoresRemove = false
        /// `remove` itself never returns.
        var removeHangs = false
        /// It throws this after the download "finished" in the system
        /// (the request failed, yet the pack is here).
        var throwsAfterInstalling: (any Error)?
    }

    /// What the system's file calls do (with `files`).
    nonisolated struct FileAccess: Sendable {
        /// `descriptor(for:)` throws.
        var opens = true
        /// `url(for:)` throws, as on the iPhones of 2026-11-08 and 2026-12-28.
        var urls = true
        /// `fclonefileat` fails with this.
        var cloneErrno: Int32 = 0
        var copyErrno: Int32 = 0
        var free: Int64? = nil
        var versions: [Pack: Int] = [:]
    }

    private struct Inner {
        var installed: Set<String> = []
        var downloading: [String: Double] = [:]
        /// Local per the system, yet its files don't resolve.
        var unreadable: Set<String> = []
        /// Local per the system, its file lookups refused (`PackResolution.blocked`).
        var refused: Set<String> = []
        /// Local per the system, an older version (`PackResolution.outdated`).
        var outdated: Set<String> = []
        var unpublished: Set<String> = []
        var scripts: [String: Script] = [:]
        var requests: [String] = []
        var inFlight = 0
        var maxInFlight = 0
        var hung: [String: [CheckedContinuation<Void, any Error>]] = [:]
        var removedDuring: Set<String> = []
        /// Requests ("id") and removals ("-id"), in order.
        var log: [String] = []
        var manifestFails = false
        /// `checkForUpdates` calls that don't return until `answerCatalogue`.
        /// Local in an older version, the system not fetching the new one.
        var stalledUpdates: Set<String> = []
        var updateRequests: [String] = []
        var updateFails = false
        var catalogueHangs = false
        var catalogueWaiters: [CheckedContinuation<Void, Never>] = []
        var subscriber: AsyncStream<PackSystemEvent>.Continuation?
        /// The file calls (`PackFileSource`), scripted.
        var access = FileAccess()
        /// Paths `url(for:)` was asked for.
        var urlCalls: [String] = []
        /// Clones and copies made, by the file's last path component.
        var clones: [String] = []
        var copies: [String] = []
        /// Runs when a request "downloads" a pack (tests write its files).
        var onInstall: (@Sendable (String) -> Void)?
    }

    private let inner: Mutex<Inner>
    let seconds: Double
    let directory: URL?
    /// How long a call takes to return after its outcome (finished, failed,
    /// removed) — real calls answer a moment later, and the store must
    /// still not start the next one before.
    let returnDelay: Double
    /// With it, `directory` is the system's own folder, out of the app's
    /// reach but for the file calls; without, its files are used in place.
    let files: PackFiles?

    init(installed: Set<Pack> = [], downloading: [Pack: Double] = [:], unpublished: Set<Pack> = [],
         outdated: Set<Pack> = [], seconds: Double = 0.05, directory: URL? = nil, returnDelay: Double = 0.2, files: PackFiles? = nil) {
        var i = Inner()
        i.installed = Set(installed.map(\.rawValue)).union(outdated.map(\.rawValue))
        i.outdated = Set(outdated.map(\.rawValue))
        i.downloading = Dictionary(uniqueKeysWithValues: downloading.map { ($0.key.rawValue, $0.value) })
        i.unpublished = Set(unpublished.map(\.rawValue))
        inner = Mutex(i)
        self.seconds = seconds
        self.directory = directory
        self.returnDelay = returnDelay
        self.files = files
    }

    // the file calls
    func setAccess(_ change: (inout FileAccess) -> Void) { inner.withLock { change(&$0.access) } }
    var urlCalls: [String] { inner.withLock { $0.urlCalls } }
    var clones: [String] { inner.withLock { $0.clones } }
    var copies: [String] { inner.withLock { $0.copies } }

    func isLocal(_ pack: Pack) -> Bool { inner.withLock { $0.installed.contains(pack.rawValue) } }
    func localVersion(_ pack: Pack) -> Int? { inner.withLock { $0.access.versions[pack] ?? 1 } }
    func freeBytes() -> Int64? { inner.withLock { $0.access.free } }

    func open(_ path: String, in pack: Pack) throws -> Int32 {
        guard let directory, inner.withLock({ $0.access.opens }) else { throw POSIXError(.EPERM) }
        let fd = Darwin.open(directory.appending(path: path).path(percentEncoded: false), O_RDONLY)
        guard fd >= 0 else { throw errno == ENOENT ? PackFileError.notFound(path) : POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return fd
    }

    func url(for path: String) throws -> URL {
        let allowed = inner.withLock { i in
            i.urlCalls.append(path)
            return i.access.urls
        }
        guard allowed, let directory else { throw CocoaError(.fileWriteNoPermission) }
        return directory.appending(path: path)
    }

    func clone(_ fd: Int32, to path: String) -> Int32 {
        let e = inner.withLock { i in
            i.clones.append(String(path.split(separator: "/").last ?? ""))
            return i.access.cloneErrno
        }
        return e != 0 ? e : PackFiles.cloneFile(fd, to: path)
    }

    func copy(_ fd: Int32, to path: String) -> Int32 {
        let e = inner.withLock { i in
            i.copies.append(String(path.split(separator: "/").last ?? ""))
            return i.access.copyErrno
        }
        return e != 0 ? e : PackFiles.copyFile(fd, to: path)
    }

    // test controls and observations
    func script(_ pack: Pack, _ script: Script) { inner.withLock { $0.scripts[pack.rawValue] = script } }
    /// Called with the pack's ID whenever a request installs it (the
    /// download "writes" its files: tests replace truncated ones).
    func onInstall(_ hook: @escaping @Sendable (String) -> Void) { inner.withLock { $0.onInstall = hook } }
    var requests: [String] { inner.withLock { $0.requests } }
    var log: [String] { inner.withLock { $0.log } }
    /// The log without the return marks ("<id"): calls and removals.
    var calls: [String] { log.filter { !$0.hasPrefix("<") } }
    /// `checkForUpdates` doesn't answer until `answerCatalogue`.
    func hangCatalogue() { inner.withLock { $0.catalogueHangs = true } }
    func answerCatalogue() {
        let waiting = inner.withLock { i in
            i.catalogueHangs = false
            defer { i.catalogueWaiters = [] }
            return i.catalogueWaiters
        }
        for c in waiting { c.resume() }
    }
    /// The server offers it now (the device's catalogue follows).
    func publish(_ pack: Pack) { inner.withLock { _ = $0.unpublished.remove(pack.rawValue) } }
    /// The system began a new version of an installed pack and stopped.
    func stallUpdate(_ pack: Pack, at fraction: Double, fails: Bool = false) {
        inner.withLock {
            $0.stalledUpdates.insert(pack.rawValue)
            $0.updateFails = fails
        }
        emit(pack.rawValue, .downloading(fraction))
    }
    var updateRequests: [String] { inner.withLock { $0.updateRequests } }

    func update(_ id: String) async throws {
        let fails = inner.withLock { i in
            i.updateRequests.append(id)
            return i.updateFails
        }
        if fails { throw URLError(.networkConnectionLost) }
        emit(id, .downloading(0.9))
        inner.withLock { _ = $0.stalledUpdates.remove(id) }
        emit(id, .finished)
    }

    /// The manifest can't be read (offline).
    func setManifestFails(_ on: Bool) { inner.withLock { $0.manifestFails = on } }
    var maxInFlight: Int { inner.withLock { $0.maxInFlight } }
    var inFlight: Int { inner.withLock { $0.inFlight } }
    func isInstalled(_ pack: Pack) -> Bool { inner.withLock { $0.installed.contains(pack.rawValue) } }
    /// An older version is local (on), or that version was replaced (off).
    func setOutdated(_ pack: Pack, _ on: Bool) {
        inner.withLock { i in
            if on { i.outdated.insert(pack.rawValue); i.installed.insert(pack.rawValue) } else { i.outdated.remove(pack.rawValue) }
        }
    }

    func setUnreadable(_ pack: Pack, _ on: Bool) {
        inner.withLock { if on { $0.unreadable.insert(pack.rawValue) } else { $0.unreadable.remove(pack.rawValue) } }
    }

    /// The system refuses this local pack's file lookups (`url(for:)` throws).
    func setRefused(_ pack: Pack, _ on: Bool) {
        inner.withLock { if on { $0.refused.insert(pack.rawValue) } else { $0.refused.remove(pack.rawValue) } }
    }

    /// The system finishes the download by itself (a hung request returns).
    func finish(_ pack: Pack) {
        let waiters = inner.withLock { i -> [CheckedContinuation<Void, any Error>] in
            i.installed.insert(pack.rawValue)
            i.outdated.remove(pack.rawValue)
            i.downloading[pack.rawValue] = nil
            return i.hung.removeValue(forKey: pack.rawValue) ?? []
        }
        emit(pack.rawValue, .finished)
        for w in waiters { w.resume() }
    }

    /// The pack arrives without any event (seen only by asking).
    func installSilently(_ pack: Pack) {
        inner.withLock { i in
            i.installed.insert(pack.rawValue)
            i.downloading[pack.rawValue] = nil
        }
    }

    /// The system forgets a download (local status []), no event.
    func drop(_ pack: Pack) {
        _ = inner.withLock { $0.downloading.removeValue(forKey: pack.rawValue) }
    }

    /// The system pauses the download (no network, Low Power Mode, …).
    func pause(_ pack: Pack) { emit(pack.rawValue, .paused) }

    /// The system reports progress by itself.
    func progress(_ pack: Pack, _ fraction: Double) {
        inner.withLock { $0.downloading[pack.rawValue] = fraction }
        emit(pack.rawValue, .downloading(fraction))
    }

    /// A hung request throws (the system keeps or drops the download as `keepsDownloading` says).
    func fail(_ pack: Pack, _ error: any Error, keepsDownloading: Bool = false) {
        let waiters = inner.withLock { i -> [CheckedContinuation<Void, any Error>] in
            if !keepsDownloading { i.downloading[pack.rawValue] = nil }
            return i.hung.removeValue(forKey: pack.rawValue) ?? []
        }
        for w in waiters { w.resume(throwing: error) }
    }

    private func emit(_ id: String, _ kind: PackSystemEvent.Kind) {
        let sub = inner.withLock { $0.subscriber }
        sub?.yield(PackSystemEvent(id: id, kind: kind))
    }

    func events() async -> AsyncStream<PackSystemEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: PackSystemEvent.self)
        inner.withLock { $0.subscriber = continuation }
        return stream
    }

    func manifest() async throws -> [PackManifestEntry] {
        let (unpublished, fails) = inner.withLock { ($0.unpublished, $0.manifestFails) }
        if fails { throw URLError(.notConnectedToInternet) }
        return Pack.allCases.filter { !unpublished.contains($0.rawValue) }
            .map { PackManifestEntry(id: $0.rawValue, version: 1, downloadSize: PackSizes.nominal[$0] ?? 0) }
    }

    func checkForUpdates() async throws -> (updating: Set<String>, removed: Set<String>) {
        if inner.withLock({ $0.catalogueHangs }) {
            await withCheckedContinuation { c in inner.withLock { $0.catalogueWaiters.append(c) } }
        }
        return ([], [])
    }

    func ensureLocalAvailability(_ id: String) async throws {
        let (script, unpublished, start) = inner.withLock { i -> (Script, Bool, Double) in
            i.requests.append(id)
            i.log.append(id)
            i.inFlight += 1
            i.maxInFlight = max(i.maxInFlight, i.inFlight)
            i.removedDuring.remove(id)
            var s = i.scripts[id] ?? Script()
            let script = s
            if !s.failures.isEmpty { s.failures.removeFirst() } else if s.hangs > 0 { s.hangs -= 1 }
            s.throwsAfterInstalling = nil
            i.scripts[id] = s
            return (script, i.unpublished.contains(id), i.downloading[id] ?? 0)
        }
        let result: Result<Void, any Error>
        do {
            try await body(id, script: script, unpublished: unpublished, start: start)
            result = .success(())
        } catch {
            result = .failure(error)
        }
        // like the real call, it returns a while after the system's
        // `finished` (or a `remove`): it counts as in flight until then, so
        // a store that started the next call early shows up as an overlap
        if returnDelay > 0 { try? await Task.sleep(for: .seconds(returnDelay)) }
        inner.withLock { i in
            i.inFlight -= 1
            i.log.append("<" + id)
        }
        try result.get()
    }

    private func body(_ id: String, script: Script, unpublished: Bool, start: Double) async throws {
        if unpublished { throw ManagedBackgroundAssetsError.assetPackNotFound(withID: id) }
        if inner.withLock({ $0.installed.contains(id) }) { return }
        if let error = script.failures.first {
            try await Task.sleep(for: .milliseconds(5))
            throw error
        }
        if script.hangs > 0 {
            if !script.silent {
                inner.withLock { $0.downloading[id] = $0.downloading[id] ?? 0 }
                emit(id, .began)
            }
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                inner.withLock { $0.hung[id, default: []].append(c) }
            }
            return
        }
        inner.withLock { $0.downloading[id] = start }
        emit(id, .began)
        let steps = 20
        for i in 1 ... steps {
            try await Task.sleep(for: .seconds(seconds / Double(steps)))
            if inner.withLock({ $0.removedDuring.contains(id) }) {
                throw CancellationError()
            }
            let f = start + (1 - start) * Double(i) / Double(steps)
            inner.withLock { $0.downloading[id] = f }
            emit(id, .downloading(f))
        }
        // removed while it ran: gone, never installed (one step with the check)
        let removed = inner.withLock { i -> Bool in
            if i.removedDuring.contains(id) { return true }
            i.installed.insert(id)
            i.downloading[id] = nil
            return false
        }
        if removed { throw CancellationError() }
        inner.withLock { $0.onInstall }?(id)
        emit(id, .finished)
        if let error = script.throwsAfterInstalling { throw error }
    }

    func remove(_ id: String) async throws {
        if inner.withLock({ $0.scripts[id]?.removeHangs == true }) {
            inner.withLock { $0.log.append("-" + id) }
            try await Task.sleep(for: .seconds(3600))
            return
        }
        let waiters = inner.withLock { i -> [CheckedContinuation<Void, any Error>] in
            i.installed.remove(id)
            i.downloading[id] = nil
            i.removedDuring.insert(id)
            i.log.append("-" + id)
            if i.scripts[id]?.ignoresRemove == true { return [] }
            return i.hung.removeValue(forKey: id) ?? []
        }
        for w in waiters { w.resume(throwing: CancellationError()) }
    }

    func localStatus(_ id: String) async -> PackSystemStatus {
        inner.withLock { i in
            PackSystemStatus(downloading: i.downloading[id] != nil, downloaded: i.installed.contains(id),
                             outOfDate: i.stalledUpdates.contains(id), raw: (i.downloading[id] != nil ? 32 : 0) | (i.installed.contains(id) ? 64 : 0))
        }
    }

    func resolve() -> PackResolution {
        if let files { return files.resolve(self) }
        let (installed, unreadable, old, refused) = inner.withLock { ($0.installed, $0.unreadable, $0.outdated, $0.refused) }
        let scanned = directory.map { DataLocator.scan(directory: $0) }
        var archives: [Archive: URL] = [:]
        var have: Set<Pack> = []
        var local: Set<Pack> = []
        var outdated: Set<Pack> = []
        var folders: [Pack: URL] = [:]
        var blocked: Set<Pack> = []
        for pack in Pack.allCases where installed.contains(pack.rawValue) {
            local.insert(pack)
            if refused.contains(pack.rawValue) { blocked.insert(pack); continue }
            if old.contains(pack.rawValue) { outdated.insert(pack); continue }
            guard !unreadable.contains(pack.rawValue) else { continue }
            have.insert(pack)
            for archive in pack.archives { archives[archive] = scanned?.url(for: archive) }
            // a test's pack folder (`<directory>/plantid/pipeline.json`,
            // `<directory>/refphotos/index.json`): the integrity check reads it
            let marker: String? = switch pack {
            case .plantid: "\(PlantIDFiles.folder)/\(PlantIDFiles.pipeline)"
            case .refphotos: "\(RefPhotoFiles.folder)/\(RefPhotoFiles.index)"
            case .encoderH17p, .encoderH18p, .encoderH19p: "\(pack.rawValue)/\(EncoderFiles.manifest)"
            default: nil
            }
            if let directory, let marker, FileManager.default.fileExists(atPath: directory.appending(path: marker).path(percentEncoded: false)) {
                folders[pack] = directory.appending(path: marker).deletingLastPathComponent()
            }
        }
        return PackResolution(location: DataLocation(origin: .assetPacks, archives: archives), installed: have,
                              systemLocal: local, plantID: folders[.plantid], outdated: outdated, folders: folders, blocked: blocked,
                              refPhotos: folders[.refphotos].flatMap(RefPhotoSource.init(folder:)))
    }
}
#endif
