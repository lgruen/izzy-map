import CryptoKit
import Foundation
import IzzyKit
import Synchronization
import os

/// The system's ways to a pack's files, as `PackFiles` uses them: the real
/// ones (`ApplePackSystem`), or scripted (`FakePackSystem`). All of it is
/// synchronous file-system work: off the main thread.
nonisolated protocol PackFileSource: Sendable {
    /// `assetPackIsAvailableLocally`.
    func isLocal(_ pack: Pack) -> Bool
    /// `localVersion(ofAssetPackWithID:)`, where iOS has it (27.2).
    func localVersion(_ pack: Pack) -> Int?
    /// `descriptor(for:)`: the file opened for reading; the caller closes it.
    /// Throws `PackFileError.notFound` when the pack has no such file.
    func open(_ path: String, in pack: Pack) throws -> Int32
    /// `url(for:)`. Returns a URL even for a file that doesn't exist.
    func url(for path: String) throws -> URL
    /// Clones an open file (`fclonefileat`): 0, or the errno.
    func clone(_ fd: Int32, to path: String) -> Int32
    /// Copies an open file's bytes (`fcopyfile`): 0, or the errno.
    func copy(_ fd: Int32, to path: String) -> Int32
    /// What is really free (nothing promises that iOS purges in time).
    func freeBytes() -> Int64?
}

extension PackFileSource {
    nonisolated func clone(_ fd: Int32, to path: String) -> Int32 { PackFiles.cloneFile(fd, to: path) }
    nonisolated func copy(_ fd: Int32, to path: String) -> Int32 { PackFiles.copyFile(fd, to: path) }

    nonisolated func freeBytes() -> Int64? {
        (try? URL(filePath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
    }
}

nonisolated enum PackFileError: Error, Equatable {
    /// The pack has no file at this path.
    case notFound(String)
    /// A path in a pack's own list that leads out of its folder.
    case unsafePath(String)
}

/// How a pack's files were reached the last time (Diagnostics).
nonisolated struct PackAccess: Sendable {
    nonisolated enum Route: String, Sendable {
        case clone, copy
        case url = "url(for:)"
        /// Each file opened when it is read (reference photos).
        case inPlace = "descriptor(for:) on demand"
    }
    var route: Route?
    /// The clone (or copy) was there from an earlier look.
    var reused = false
    /// The files are of the last version that could be reached.
    var isOlder = false
    /// The app's own folder with the clone or copy.
    var folder: URL?
    /// Its files' sizes. A clone shares its blocks with the system's file.
    var bytes: Int64 = 0
    var version: Int?
    /// Why each other way didn't work.
    var openError: (any Error)?
    var cloneErrno: Int32?
    var urlError: (any Error)?
    var copyErrno: Int32?
}

/// The packs' files as MapLibre and Core AI need them: at a path.
///
/// Background Assets has one call for that, `url(for:)`, and on two iPhones it
/// began to throw for EVERY pack at once ("no permission to save Staged
/// Subpaths.plist", 2026-11-08 and 2026-12-28), across restarts, until IzzyMap
/// was reinstalled. Why is unknown. The second time nothing had been removed;
/// a newly downloaded pack had just finished. Both times `descriptor(for:)`
/// still opened every file at its full size, so the files are taken from there:
///
/// 1. each file is cloned from its open descriptor into the app's own
///    container (APFS: at once, sharing the blocks, no extra space);
/// 2. if iOS refuses that, `url(for:)`;
/// 3. if that is refused too, a plain copy, which takes the space twice
///    (`needsCopy`: seconds per GB, so the store runs it on its own).
///
/// A pack's folder is `<root>/<pack>/<version>-<identity of its files>/`
/// ("…-copy" for a copy), laid out like the pack. It is made under a temporary
/// name and renamed, so a folder with its final name is complete; the same
/// identity on a later launch is used as it is. A new pack version gets a new
/// folder beside the old one, which goes at the NEXT launch: MapLibre opens
/// its archive by path for every read, and Core AI may still have files open.
/// Until a new version can be reached, the last finished folder keeps serving.
///
/// The reference photos (~18,000 files) are not cloned: each is opened when it
/// is shown (`RefPhotoSource`). Staging their folder with `url(for:)` took
/// 11.8 s of a 12.2 s launch lookup (iPhone, 2026-12-28).
nonisolated final class PackFiles: Sendable {
    let root: URL
    private let state = Mutex(State())
    private static let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "Packs")
    private static let copySuffix = "-copy", temporary = ".tmp-"

    /// What a pack's files are at now: the map archives, or its folder.
    private struct Located {
        var archives: [Archive: URL] = [:]
        var folder: URL?
    }

    private struct State {
        /// The first look of the process: only then does nothing use an old folder.
        var tidied = false
        /// `url(for:)`'s answer, by the identity it was asked for. Valid for
        /// this process; not asked again while the files are readable there.
        var staged: [Pack: (key: String, files: Located)] = [:]
        /// Clones iOS refuses on principle, not tried again this launch.
        var cloneRefused: [Pack: (key: String, errno: Int32)] = [:]
        var copyFailed: [Pack: (key: String, errno: Int32, free: Int64?)] = [:]
        /// Versions copied this launch: a second copy of the same one is never
        /// made, whatever its files' identities do (gigabytes each time).
        var copied: [Pack: Int] = [:]
    }

    private enum Outcome {
        case ready(Located)
        /// Plant ID's tables from before their current format.
        case outdated
        /// Only a copy is left to try, and there is room for it.
        case needsCopy
        /// … and this many bytes too few.
        case noSpace(Int64)
        /// iOS refuses every way.
        case blocked
        /// The files aren't there (being moved?).
        case unreadable
    }

    init(root: URL = URL.applicationSupportDirectory.appending(path: "PackFiles", directoryHint: .isDirectory)) {
        self.root = root
    }

    static func cloneFile(_ fd: Int32, to path: String) -> Int32 {
        fclonefileat(fd, AT_FDCWD, path, 0) == 0 ? 0 : errno
    }

    static func copyFile(_ fd: Int32, to path: String) -> Int32 {
        let out = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard out >= 0 else { return errno }
        defer { close(out) }
        return fcopyfile(fd, out, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 ? 0 : errno
    }

    // MARK: Looking

    /// Which packs are on the device and where their files are now, cloned
    /// if need be.
    func resolve(_ source: any PackFileSource) -> PackResolution {
        state.withLock { s in
            var found = PackResolution(location: .none, installed: [], systemLocal: [])
            var archives: [Archive: URL] = [:]
            if !s.tidied { removeAll(in: root, except: Set(Pack.allCases.map(\.rawValue))) }
            for pack in Pack.allCases {
                let start = ContinuousClock.now
                guard source.isLocal(pack) else {
                    s.staged[pack] = nil
                    if !s.tidied { try? FileManager.default.removeItem(at: home(pack)) }
                    continue
                }
                defer { found.took[pack] = start.duration(to: .now) }
                found.systemLocal.insert(pack)
                var access = PackAccess(version: source.localVersion(pack))
                defer { found.access[pack] = access }
                if pack == .refphotos {
                    switch photos(source, &access) {
                    case let .success(photos):
                        found.refPhotos = photos
                        found.installed.insert(pack)
                    case let .failure(e):
                        if e.refused { found.blocked.insert(pack) }
                    }
                    continue
                }
                let outcome = look(pack, source, &s, &access)
                var files: Located?
                if case let .ready(now) = outcome { files = now } else if let folder = lastFolder(pack) {
                    files = located(pack, folder, reused: true, &access)
                    access.isOlder = true
                }
                if !s.tidied { tidy(pack, access) }
                if let files {
                    found.installed.insert(pack)
                    archives.merge(files.archives) { a, _ in a }
                    if let folder = files.folder {
                        found.folders[pack] = folder
                        if pack == .plantid { found.plantID = folder }
                    }
                }
                switch outcome {
                case .ready, .unreadable: break
                case .needsCopy: found.needsCopy.insert(pack)
                case .outdated where files == nil: found.outdated.insert(pack)
                case let .noSpace(short) where files == nil: found.noSpace[pack] = short
                case .blocked where files == nil: found.blocked.insert(pack)
                default: break
                }
            }
            s.tidied = true
            found.location = DataLocation(origin: .assetPacks, archives: archives)
            return found
        }
    }

    private func look(_ pack: Pack, _ source: any PackFileSource, _ s: inout State, _ access: inout PackAccess) -> Outcome {
        let files: [OpenFile]?
        do { files = try open(pack, source) } catch {
            files = nil
            access.openError = error
            if pack == .plantid, case .notFound? = error as? PackFileError, isOlderPlantID(source) {
                Self.logger.notice("plantid: local without \(PlantIDFiles.currentMarker, privacy: .public): an older version")
                return .outdated
            }
            Self.logger.error("\(pack.rawValue, privacy: .public): descriptor(for:) failed: \(String(describing: error), privacy: .public)")
        }
        let key = files.map { Self.key($0, version: access.version) }
        // 1. the app's own clone (or a copy made earlier)
        if let files, let key {
            access.bytes = files.reduce(0) { $0 + $1.size }
            for name in [key, key + Self.copySuffix] {
                let folder = home(pack).appending(path: name, directoryHint: .isDirectory)
                if Self.isComplete(folder, files) { return .ready(located(pack, folder, reused: true, &access)) }
            }
            if let known = s.cloneRefused[pack], known.key == key {
                access.cloneErrno = known.errno
            } else {
                let folder = home(pack).appending(path: key, directoryHint: .isDirectory)
                let start = ContinuousClock.now
                let e = make(folder, files) { source.clone($0, to: $1) }
                if e == 0 {
                    Self.logger.info("\(pack.rawValue, privacy: .public): cloned \(files.count) files in \(start.duration(to: .now), privacy: .public)")
                    return .ready(located(pack, folder, reused: false, &access))
                }
                access.cloneErrno = e
                Self.logger.error("\(pack.rawValue, privacy: .public): clone failed, errno \(e)")
                if [EPERM, EACCES, ENOTSUP, EXDEV].contains(e) { s.cloneRefused[pack] = (key, e) }
            }
            if let known = s.staged[pack], known.key == key, Self.isReadable(known.files) {
                access.route = .url
                return .ready(known.files)
            }
        }
        // 2. the system's staged file
        do {
            if let staged = try stage(pack, source) {
                if let key { s.staged[pack] = (key, staged) }
                access.route = .url
                return .ready(staged)
            }
        } catch {
            access.urlError = error
            Self.logger.error("\(pack.rawValue, privacy: .public): url(for:) threw \(String(describing: error), privacy: .public)")
        }
        guard let key else { return access.urlError == nil ? .unreadable : .blocked }
        // 3. a copy, if there is room
        if s.copied[pack] == access.version ?? 0, let folder = lastFolder(pack) {
            return .ready(located(pack, folder, reused: true, &access))
        }
        let need = access.bytes + SpacePreflight.margin
        let free = source.freeBytes()
        let short = free.map { need - $0 } ?? 0
        if let failed = s.copyFailed[pack], failed.key == key {
            access.copyErrno = failed.errno
            guard failed.errno == ENOSPC else { return .blocked }
            // it ran out although there seemed to be room: again once she has
            // made some
            if (free ?? 0) - (failed.free ?? 0) < SpacePreflight.margin { return .noSpace(max(short, SpacePreflight.margin)) }
        }
        return short > 0 ? .noSpace(short) : .needsCopy
    }

    private func located(_ pack: Pack, _ folder: URL, reused: Bool, _ access: inout PackAccess) -> Located {
        access.route = folder.lastPathComponent.hasSuffix(Self.copySuffix) ? .copy : .clone
        access.reused = reused
        access.folder = folder
        var files = Located()
        for archive in pack.archives { files.archives[archive] = folder.appending(path: archive.fileName, directoryHint: .notDirectory) }
        if let name = Self.folderName(pack) { files.folder = folder.appending(path: name, directoryHint: .isDirectory) }
        return files
    }

    /// The folder a pack's files sit in, inside the pack (map archives: none).
    private static func folderName(_ pack: Pack) -> String? {
        pack == .plantid ? PlantIDFiles.folder : pack.isEncoder ? pack.rawValue : nil
    }

    // MARK: Copying

    /// Copies a pack `resolve` named in `needsCopy`; look again afterwards.
    /// On a queue of its own: gigabytes, for seconds.
    func copy(_ pack: Pack, from source: any PackFileSource) async {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                self.copyNow(pack, source)
                done.resume()
            }
        }
    }

    private func copyNow(_ pack: Pack, _ source: any PackFileSource) {
        guard let files = try? open(pack, source) else { return }
        let version = source.localVersion(pack), key = Self.key(files, version: version)
        let start = ContinuousClock.now
        let e = make(home(pack).appending(path: key + Self.copySuffix, directoryHint: .isDirectory), files) { source.copy($0, to: $1) }
        Self.logger.notice("\(pack.rawValue, privacy: .public): copied in \(start.duration(to: .now), privacy: .public), errno \(e)")
        let free = source.freeBytes()
        state.withLock { s in
            s.copyFailed[pack] = e == 0 ? nil : (key, e, free)
            if e == 0 { s.copied[pack] = version ?? 0 }
        }
        // removed meanwhile
        if !source.isLocal(pack) { discard(pack) }
    }

    /// She asked to try again: every way is tried anew.
    func forgetFailures(_ pack: Pack) {
        state.withLock { s in
            s.cloneRefused[pack] = nil
            s.copyFailed[pack] = nil
        }
    }

    /// The pack was removed: its clone or copy goes too (or its blocks would
    /// stay on the device). Nothing may still read it.
    func discard(_ pack: Pack) {
        state.withLock { s in
            s.staged[pack] = nil
            s.cloneRefused[pack] = nil
            s.copyFailed[pack] = nil
            s.copied[pack] = nil
            try? FileManager.default.removeItem(at: home(pack))
        }
    }

    // MARK: The system's files

    /// One file of a pack, open until this is released.
    private final class OpenFile {
        let path: String
        let fd: Int32
        let size: Int64
        /// What tells this file from another version of it. Not the device
        /// number: it isn't promised to stay the same across restarts, and a
        /// changed one would mean copying gigabytes again.
        let identity: String
        let modified: timespec

        init(_ path: String, in pack: Pack, _ source: any PackFileSource) throws {
            fd = try source.open(path, in: pack)
            self.path = path
            var info = stat()
            guard fstat(fd, &info) == 0 else {
                let e = errno
                close(fd)
                throw POSIXError(POSIXErrorCode(rawValue: e) ?? .EIO)
            }
            size = Int64(info.st_size)
            modified = info.st_mtimespec
            identity = "\(path) \(info.st_ino) \(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        }

        deinit { close(fd) }

        func data() throws -> Data {
            try FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() ?? Data()
        }
    }

    /// Every file of the pack the app reads.
    private func open(_ pack: Pack, _ source: any PackFileSource) throws -> [OpenFile] {
        guard pack.isEncoder else {
            let paths = pack.archives.map(\.fileName) + pack.otherFiles.filter { !$0.hasSuffix("/") }
            return try paths.map { try OpenFile($0, in: pack, source) }
        }
        // the model is a folder: its manifest lists what is in it
        let manifest = try OpenFile("\(pack.rawValue)/\(EncoderFiles.manifest)", in: pack, source)
        let asset = EncoderFiles.asset(in: URL(filePath: "/\(pack.rawValue)")).lastPathComponent
        let listed = PackIntegrity.encoderFiles(try manifest.data()).keys.sorted()
        lseek(manifest.fd, 0, SEEK_SET)
        if let bad = listed.first(where: { !PackIntegrity.isInside($0) }) { throw PackFileError.unsafePath(bad) }
        return try [manifest] + listed.map { try OpenFile("\(pack.rawValue)/\(asset)/\($0)", in: pack, source) }
    }

    private func isOlderPlantID(_ source: any PackFileSource) -> Bool {
        do { _ = try OpenFile(PlantIDFiles.currentMarker, in: .plantid, source) } catch {
            if case .notFound? = error as? PackFileError { return true }
        }
        return false
    }

    /// `url(for:)` for each file; nil when one isn't readable there.
    private func stage(_ pack: Pack, _ source: any PackFileSource) throws -> Located? {
        let fm = FileManager.default
        func readable(_ url: URL) -> Bool { fm.isReadableFile(atPath: url.path(percentEncoded: false)) }
        var files = Located()
        for archive in pack.archives {
            let url = try source.url(for: archive.fileName)
            guard readable(url) else { return nil }
            files.archives[archive] = url
        }
        if pack.isEncoder {
            // the whole folder: iOS stages only the paths asked for
            let folder = try source.url(for: pack.rawValue)
            guard readable(folder.appending(path: EncoderFiles.manifest)) else { return nil }
            files.folder = folder
        } else {
            for path in pack.otherFiles where !path.hasSuffix("/") {
                let url = try source.url(for: path), parent = url.deletingLastPathComponent().standardizedFileURL
                guard readable(url), files.folder == nil || files.folder == parent else { return nil }
                files.folder = parent
            }
        }
        return files
    }

    private static func isReadable(_ files: Located) -> Bool {
        let paths = files.archives.values.map { $0.path(percentEncoded: false) } + (files.folder.map { [$0.path(percentEncoded: false)] } ?? [])
        return paths.allSatisfy { FileManager.default.isReadableFile(atPath: $0) }
    }

    // MARK: Reference photos

    private struct PhotosFailure: Error { let refused: Bool }

    private func photos(_ source: any PackFileSource, _ access: inout PackAccess) -> Result<RefPhotoSource, PhotosFailure> {
        let index = "\(RefPhotoFiles.folder)/\(RefPhotoFiles.index)"
        do {
            let file = try OpenFile(index, in: .refphotos, source)
            access.route = .inPlace
            return .success(RefPhotoSource(pack: source, id: "v\(access.version ?? 0) \(file.identity)"))
        } catch { access.openError = error }
        do {
            // one file, never the folder
            let url = try source.url(for: index)
            guard FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) else { return .failure(PhotosFailure(refused: false)) }
            access.route = .url
            return .success(RefPhotoSource(pack: source, id: "v\(access.version ?? 0) \(PackIntegrity.signature([url]))"))
        } catch {
            access.urlError = error
            return .failure(PhotosFailure(refused: true))
        }
    }

    /// One file's bytes, through whichever way works.
    static func data(_ path: String, in pack: Pack, _ source: any PackFileSource) throws -> Data {
        do { return try OpenFile(path, in: pack, source).data() } catch let e as PackFileError { throw e } catch {
            guard let url = try? source.url(for: path), let data = try? Data(contentsOf: url) else { throw error }
            return data
        }
    }

    static func size(_ path: String, in pack: Pack, _ source: any PackFileSource) throws -> Int64 {
        try OpenFile(path, in: pack, source).size
    }

    // MARK: The app's folders

    private func home(_ pack: Pack) -> URL { root.appending(path: pack.rawValue, directoryHint: .isDirectory) }

    private static func key(_ files: [OpenFile], version: Int?) -> String {
        let hash = SHA256.hash(data: Data(files.map(\.identity).joined(separator: "\n").utf8))
        return "v\(version ?? 0)-" + hash.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func isComplete(_ folder: URL, _ files: [OpenFile]) -> Bool {
        files.allSatisfy { file in
            var info = stat()
            return stat(folder.appending(path: file.path).path(percentEncoded: false), &info) == 0 && Int64(info.st_size) == file.size
        }
    }

    /// The newest finished folder with every file this build reads.
    private func lastFolder(_ pack: Pack) -> URL? {
        let fm = FileManager.default
        func has(_ folder: URL, _ path: String) -> Bool { fm.isReadableFile(atPath: folder.appending(path: path).path(percentEncoded: false)) }
        func isWhole(_ folder: URL) -> Bool {
            guard pack.isEncoder else { return (pack.archives.map(\.fileName) + pack.otherFiles).allSatisfy { has(folder, $0) } }
            let dir = folder.appending(path: pack.rawValue, directoryHint: .isDirectory), asset = EncoderFiles.asset(in: dir)
            let listed = PackIntegrity.encoderFiles(dir.appending(path: EncoderFiles.manifest))
            return !listed.isEmpty && listed.keys.allSatisfy { has(asset, $0) }
        }
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast }
        let all = (try? fm.contentsOfDirectory(at: home(pack), includingPropertiesForKeys: [.creationDateKey])) ?? []
        return all.filter { !$0.lastPathComponent.hasPrefix(Self.temporary) && isWhole($0) }.max { date($0) < date($1) }
    }

    /// Puts every file where the pack has it, all or nothing: 0, or the errno.
    private func make(_ folder: URL, _ files: [OpenFile], put: (Int32, String) -> Int32) -> Int32 {
        let fm = FileManager.default
        let part = folder.deletingLastPathComponent().appending(path: Self.temporary + UUID().uuidString, directoryHint: .isDirectory)
        func failed(_ e: Int32) -> Int32 {
            try? fm.removeItem(at: part)
            return e
        }
        do {
            try fm.createDirectory(at: part, withIntermediateDirectories: true)
            // a clone of what iOS downloads again by itself
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var root = root
            try root.setResourceValues(values)
        } catch { return failed(Self.code(of: error)) }
        for file in files {
            let url = part.appending(path: file.path, directoryHint: .notDirectory), path = url.path(percentEncoded: false)
            do { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) } catch { return failed(Self.code(of: error)) }
            let e = put(file.fd, path)
            guard e == 0 else { return failed(e) }
            // the source's date, also on a copy: checks are remembered by it
            var times = [file.modified, file.modified]
            utimensat(AT_FDCWD, path, &times, 0)
            guard fm.isReadableFile(atPath: path) else { return failed(EACCES) }
        }
        guard Self.isComplete(part, files) else { return failed(EIO) }
        // a folder with files missing from it
        try? fm.removeItem(at: folder)
        guard rename(part.path(percentEncoded: false), folder.path(percentEncoded: false)) == 0 else { return failed(errno) }
        return 0
    }

    private static func code(of error: any Error) -> Int32 {
        let ns = error as NSError
        let posix = ns.domain == NSPOSIXErrorDomain ? ns : ns.userInfo[NSUnderlyingErrorKey] as? NSError
        return posix.map { Int32($0.code) } ?? EIO
    }

    /// At launch: half-made folders, and those of versions that are gone.
    /// (With `url(for:)` nothing of ours is in use, so everything goes.)
    private func tidy(_ pack: Pack, _ access: PackAccess) {
        guard access.route != nil else { return removeAll(in: home(pack)) { $0.hasPrefix(Self.temporary) } }
        removeAll(in: home(pack), except: Set([access.folder?.lastPathComponent].compactMap { $0 }))
    }

    private func removeAll(in folder: URL, except kept: Set<String>) { removeAll(in: folder) { !kept.contains($0) } }

    private func removeAll(in folder: URL, where gone: (String) -> Bool) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [] where gone(name) {
            try? fm.removeItem(at: folder.appending(path: name))
        }
    }
}

/// Where the reference photos are read from: the pack, file by file through
/// the system, or a folder (a developer's, a test's).
nonisolated struct RefPhotoSource: Sendable, Equatable {
    /// Another one for another version of the photos.
    let id: String
    /// Names are the index's (`RefPhotoFiles.index`, "p1.avif").
    let data: @Sendable (String) throws -> Data
    let size: @Sendable (String) throws -> Int64

    init(pack source: any PackFileSource, id: String) {
        self.id = id
        data = { try PackFiles.data("\(RefPhotoFiles.folder)/\($0)", in: .refphotos, source) }
        size = { try PackFiles.size("\(RefPhotoFiles.folder)/\($0)", in: .refphotos, source) }
    }

    /// nil: no index in it.
    init?(folder: URL) {
        let index = folder.appending(path: RefPhotoFiles.index)
        guard FileManager.default.isReadableFile(atPath: index.path(percentEncoded: false)) else { return nil }
        id = PackIntegrity.signature([index])
        data = { try Data(contentsOf: folder.appending(path: $0)) }
        size = {
            var info = stat()
            guard stat(folder.appending(path: $0).path(percentEncoded: false), &info) == 0 else {
                throw errno == ENOENT ? PackFileError.notFound($0) : POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return Int64(info.st_size)
        }
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    /// The integrity check: the index and a sample of the photos' sizes. A
    /// photo that can't be opened says nothing (`PackIntegrity.refPhotos`).
    func check() -> PackIntegrity.Report {
        func verdict<T>(_ body: () throws -> T) -> Result<T, PackIntegrity.FileCheck.Verdict> {
            do { return .success(try body()) } catch PackFileError.notFound { return .failure(.missing) } catch {
                return .failure(.unreadable(error.localizedDescription))
            }
        }
        return PackIntegrity.refPhotos(prefix: RefPhotoFiles.folder + "/", size: { name in verdict { try size(name) } },
                                       read: { name in verdict { try data(name) } })
    }
}
