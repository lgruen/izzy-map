import CryptoKit
import Foundation

/// Cheap, offline checks that a pack's files are COMPLETE — the system's
/// "downloaded" can't be trusted after the device ran out of space during a
/// Background Assets download (field report, iPad Pro, iPadOS 27.2,
/// 2026-11-06: status [downloaded], yet topo_tas.pmtiles held 104 MB of
/// 2.04 GB and plantid/v3-head.bin 84 of 119 MB). Every check reads only
/// what the file says about its own extent (a PMTiles header)
/// or a size the pack itself records (pipeline.json,
/// refphotos/index.json) — no hashing, nothing re-read in full.
///
/// A check that can't READ a file (data protection while locked, a move in
/// progress) is `inconclusive`, never "damaged": only positive evidence of
/// missing bytes triggers a repair.
public enum PackIntegrity {
    /// One file's verdict.
    public struct FileCheck: Sendable, Equatable {
        public enum Verdict: Error, Sendable, Equatable {
            case ok
            /// Shorter than its own header / the pack's record says.
            case truncated
            /// Listed by the pack, absent.
            case missing
            /// Present but not what it should be (bad magic, cut-off JSON).
            case malformed(String)
            /// Couldn't be read: no verdict.
            case unreadable(String)
        }

        /// The path inside the pack ("topo_tas.pmtiles", "plantid/v3-head.bin").
        public var path: String
        public var have: Int64?
        public var need: Int64?
        /// `need` is a lower bound (the file ends before its own last record).
        public var atLeast = false
        public var verdict: Verdict

        public init(path: String, have: Int64?, need: Int64?, atLeast: Bool = false, verdict: Verdict) {
            self.path = path
            self.have = have
            self.need = need
            self.atLeast = atLeast
            self.verdict = verdict
        }

        public var isDamaged: Bool {
            switch verdict {
            case .truncated, .missing, .malformed: true
            case .ok, .unreadable: false
            }
        }

        /// "size ok (2,044,499,329 bytes)", "TRUNCATED (have 103,546,880, need 2,044,499,329)".
        public var line: String {
            func n(_ v: Int64?) -> String { v.map { $0.formatted(.number.locale(Locale(identifier: "en_AU"))) } ?? "?" }
            return switch verdict {
            case .ok: "size ok (\(n(have)) bytes)"
            case .truncated: "TRUNCATED (have \(n(have)), need \(atLeast ? "≥ " : "")\(n(need)))"
            case .missing: "MISSING"
            case let .malformed(why): "DAMAGED (\(why); have \(n(have)) bytes)"
            case let .unreadable(why): "not checked (\(why))"
            }
        }
    }

    /// A pack's verdict: its files, worst first in `damaged`.
    public struct Report: Sendable, Equatable {
        public var files: [FileCheck]
        public init(files: [FileCheck]) { self.files = files }
        public var isDamaged: Bool { files.contains(where: \.isDamaged) }
        public var damaged: [FileCheck] { files.filter(\.isDamaged) }
        public var isConclusive: Bool { !files.contains { if case .unreadable = $0.verdict { true } else { false } } }
        /// "plantid/v3-head.bin TRUNCATED (have …, need …)" for the first damaged file.
        public var summary: String? { damaged.first.map { "\($0.path) \($0.line)" } }
    }

    // MARK: PMTiles

    /// A PMTiles v3 archive must reach the end of every section its header
    /// names (root and leaf directories, metadata, tile data).
    public static func pmtiles(_ url: URL, path: String) -> FileCheck {
        let have: Int64
        switch size(url) {
        case let .success(s): have = s
        case let .failure(f): return FileCheck(path: path, have: nil, need: nil, verdict: f)
        }
        guard have >= Int64(PMTiles.headerLength) else {
            return FileCheck(path: path, have: have, need: Int64(PMTiles.headerLength), atLeast: true, verdict: .truncated)
        }
        let head: Data
        switch read(url, offset: 0, count: PMTiles.headerLength) {
        case let .success(d): head = d
        case let .failure(f): return FileCheck(path: path, have: have, need: nil, verdict: f)
        }
        let header: PMTiles.Header
        do throws(PMTilesError) { header = try PMTiles.Header(parsing: head) } catch {
            return FileCheck(path: path, have: have, need: nil, verdict: .malformed(error.description))
        }
        let ends = [header.rootOffset &+ header.rootLength, header.metadataOffset &+ header.metadataLength,
                    header.leafDirectoryOffset &+ header.leafDirectoryLength, header.tileDataOffset &+ header.tileDataLength]
        let need = Int64(clamping: ends.max() ?? 0)
        return FileCheck(path: path, have: have, need: need, verdict: have >= need ? .ok : .truncated)
    }

    // MARK: Plant ID

    /// The plant-ID folder: each file the app `required`s (the pack's own
    /// list) present, at the size pipeline.json's `files` records for it
    /// (`bytes` — build_ship.py writes it, build_packs.py asserts `files` =
    /// the packed set). Names pipeline.json records beyond `required` are
    /// ignored: only what the app reads can make it a damaged pack. `prefix`
    /// names them in the report.
    public static func plantID(_ dir: URL, prefix: String = "plantid/", required: [String]) -> Report {
        let (manifest, json) = manifest(dir.appending(path: "pipeline.json"), prefix: prefix)
        let recorded = entries(json?["files"])
        return Report(files: [manifest] + Set(required).sorted().filter { $0 != "pipeline.json" }.map {
            sized(dir.appending(path: $0), path: prefix + $0, need: recorded[$0]?.bytes)
        })
    }

    /// An encoder's files at the sizes its `manifest` (`encoder.files`,
    /// compile_coreai.py) records.
    public static func encoder(_ asset: URL, manifest url: URL, prefix: String) -> Report {
        let (manifest, _) = manifest(url, prefix: prefix)
        return Report(files: [manifest] + encoderFiles(url).sorted { $0.key < $1.key }.map {
            sized(asset.appending(path: $0.key), path: "\(prefix)\(asset.lastPathComponent)/\($0.key)", need: $0.value.bytes)
        })
    }

    /// What an encoder's manifest records per file (empty: unreadable).
    public static func encoderFiles(_ manifest: URL) -> [String: (bytes: Int64?, sha256: String?)] {
        (try? Data(contentsOf: manifest)).map(encoderFiles) ?? [:]
    }

    public static func encoderFiles(_ manifest: Data) -> [String: (bytes: Int64?, sha256: String?)] {
        let json = try? JSONSerialization.jsonObject(with: manifest) as? [String: Any]
        return entries((json?["encoder"] as? [String: Any])?["files"])
    }

    /// A path a manifest lists stays inside its folder: relative, no "..",
    /// "." or empty part (the app creates files at these paths).
    public static func isInside(_ path: String) -> Bool {
        !path.isEmpty && !path.contains("\0")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private static func entries(_ files: Any?) -> [String: (bytes: Int64?, sha256: String?)] {
        ((files as? [String: [String: Any]]) ?? [:]).mapValues { (($0["bytes"] as? NSNumber)?.int64Value, $0["sha256"] as? String) }
    }

    private static func manifest(_ url: URL, prefix: String) -> (FileCheck, [String: Any]?) {
        let path = prefix + url.lastPathComponent
        let have: Int64
        switch size(url) {
        case let .success(s): have = s
        case let .failure(f): return (FileCheck(path: path, have: nil, need: nil, verdict: f), nil)
        }
        switch read(url, offset: 0, count: Int(clamping: have)) {
        case let .failure(f): return (FileCheck(path: path, have: have, need: nil, verdict: f), nil)
        case let .success(data):
            // a cut-off JSON file: its end is missing
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return (FileCheck(path: path, have: have, need: nil, verdict: .malformed("not valid JSON")), nil) }
            return (FileCheck(path: path, have: have, need: have, verdict: .ok), json)
        }
    }

    private static func sized(_ url: URL, path: String, need: Int64?) -> FileCheck {
        switch size(url) {
        case let .success(have):
            let verdict: FileCheck.Verdict = need.map { have == $0 ? .ok : have < $0 ? .truncated : .malformed("larger than recorded") } ?? .ok
            return FileCheck(path: path, have: have, need: need, verdict: verdict)
        case let .failure(f): return FileCheck(path: path, have: nil, need: need, verdict: f)
        }
    }

    /// Whether every file `manifest` records for the encoder `asset` is there
    /// with the recorded SHA-256; nil: nothing recorded, or a file can't be
    /// read. Reads the whole model.
    public static func encoderMatchesRecord(_ asset: URL, manifest: URL) -> Bool? {
        let files = encoderFiles(manifest)
        guard !files.isEmpty else { return nil }
        for (name, entry) in files {
            guard let want = entry.sha256 else { return nil }
            let url = asset.appending(path: name)
            if case .failure(.missing) = size(url) { return false }
            guard let have = sha256(url) else { return nil }
            if have != want { return false }
        }
        return true
    }

    private static func sha256(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        do {
            while try autoreleasepool(invoking: {
                guard let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty else { return false }
                hash.update(data: chunk)
                return true
            }) {}
        } catch { return nil }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Reference photos

    /// `index.json` parses, and a sample of the photos it lists (evenly
    /// spread, `sample` of them) is at the recorded `bytes` where present.
    /// A photo that isn't found or can't be read is no verdict: iOS hands a
    /// pack's files out one requested path at a time, and a "missing" photo
    /// once removed a complete refphotos pack (device, 2026-11-08). Only a
    /// photo shorter than recorded is evidence.
    public static func refPhotos(_ dir: URL, prefix: String = "refphotos/", sample: Int = 64) -> Report {
        refPhotos(prefix: prefix, sample: sample, size: { size(dir.appending(path: $0)) }, read: { name in
            let url = dir.appending(path: name)
            return size(url).flatMap { read(url, offset: 0, count: Int(clamping: $0)) }
        })
    }

    /// The same for photos that aren't in a folder the app can look into:
    /// `size` and `read` get a file's name in the pack's folder.
    public static func refPhotos(prefix: String, sample: Int = 64, size: (String) -> Result<Int64, FileCheck.Verdict>,
                                 read: (String) -> Result<Data, FileCheck.Verdict>) -> Report {
        var out: [FileCheck] = []
        let data: Data
        switch read("index.json") {
        case let .success(d): data = d
        case let .failure(f): return Report(files: [FileCheck(path: prefix + "index.json", have: nil, need: nil, verdict: f)])
        }
        let have = Int64(data.count)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let photos = json["photos"] as? [String: Any]
        else {
            return Report(files: [FileCheck(path: prefix + "index.json", have: have, need: nil, verdict: .malformed("not valid JSON"))])
        }
        out.append(FileCheck(path: prefix + "index.json", have: have, need: have, verdict: .ok))
        let keys = photos.keys.sorted()
        guard !keys.isEmpty else { return Report(files: out) }
        let n = min(sample, keys.count)
        var picked: [String] = []
        for i in 0 ..< n { picked.append(keys[i * keys.count / n]) }
        if let last = keys.last, !picked.contains(last) { picked.append(last) }
        for key in picked {
            guard let entry = photos[key] as? [String: Any], let file = entry["file"] as? String, !file.isEmpty else { continue }
            let need = (entry["bytes"] as? NSNumber)?.int64Value
            switch size(file) {
            case let .success(s):
                let verdict: FileCheck.Verdict = need.map { s == $0 ? .ok : s < $0 ? .truncated : .malformed("larger than recorded") } ?? (s > 0 ? .ok : .truncated)
                out.append(FileCheck(path: prefix + file, have: s, need: need, verdict: verdict))
            case .failure(.missing):
                out.append(FileCheck(path: prefix + file, have: nil, need: need, verdict: .unreadable("not found")))
            case let .failure(f):
                out.append(FileCheck(path: prefix + file, have: nil, need: need, verdict: f))
            }
        }
        return Report(files: out)
    }

    // MARK: Signature

    /// What a cached verdict is keyed on: each file's path, size and
    /// modification time (a new pack version = new files = a new check).
    public static func signature(_ urls: [URL]) -> String {
        urls.map { url in
            let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return "\(url.path(percentEncoded: false)) \(v?.fileSize ?? -1) \(Int(v?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
        }.joined(separator: "|")
    }

    // MARK: File access

    private static func size(_ url: URL) -> Result<Int64, FileCheck.Verdict> {
        var info = stat()
        guard stat(url.path(percentEncoded: false), &info) == 0 else {
            let e = errno
            return .failure(e == ENOENT || e == ENOTDIR ? .missing : .unreadable(String(cString: strerror(e))))
        }
        return .success(Int64(info.st_size))
    }

    private static func read(_ url: URL, offset: Int64, count: Int) -> Result<Data, FileCheck.Verdict> {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .failure(.unreadable("can't open")) }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
            let d = try handle.read(upToCount: count) ?? Data()
            return .success(d)
        } catch {
            return .failure(.unreadable(error.localizedDescription))
        }
    }
}
