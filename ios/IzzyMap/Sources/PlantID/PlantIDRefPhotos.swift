import Foundation
import ImageIO
import IzzyKit
import os
import SwiftUI

/// The `refphotos` pack's index.json (pipeline/plantid/build_refphotos_v2.py):
/// one photo per class, keyed by name, with the class index `u` (= the
/// v2-labels row), the file and the ready-made attribution line; a
/// `caption` ("Herbarium specimen", "Hand-held sprig") when no field photo
/// was acceptable and a specimen or hand-held photo stands in.
nonisolated struct PlantIDRefIndex: Decodable, Sendable {
    struct Photo: Decodable, Sendable {
        var u: Int?
        var file: String
        var attribution: String
        var license: String?
        var licence: String?
        var caption: String?
        /// plants.json ids of the Understorey Network profiles this class
        /// is (from v2-labels `un.ids`; packs built before 2026-11-07 lack it).
        var un: [Int]?
    }

    var built: String?
    var count: Int?
    var photos: [String: Photo]
}

/// One reference photo: its file and where to read it, the credit to show with it (complete:
/// author, licence, source) and what it shows when it isn't a field photo.
nonisolated struct PlantIDRefPhoto: Sendable, Equatable {
    /// Its name in the pack's folder ("p1.avif").
    let file: String
    let source: RefPhotoSource
    let attribution: String
    var caption: String?
    /// The species whose photo stands in for a subspecies/variety profile.
    var matchedSpecies: String? = nil
}

/// Reference photos for Identify, read from the `refphotos` pack once it
/// is on the device (a DEBUG `-dataDir` run: the staged pack or the
/// pipeline's output beside it). Until then `photo(for:)` is nil and the
/// views show the guide's photo or a name plate.
@MainActor
@Observable
final class PlantIDRefPhotos {
    static let shared = PlantIDRefPhotos()

    /// Where the photos are read from; set once the index has been read.
    private(set) var source: RefPhotoSource?
    private(set) var count = 0
    private(set) var built: String?
    @ObservationIgnored private var byClass: [Int: PlantIDRefIndex.Photo] = [:]
    @ObservationIgnored private var byName: [String: PlantIDRefIndex.Photo] = [:]
    @ObservationIgnored private var byPlant: [Int: PlantIDRefIndex.Photo] = [:]
    @ObservationIgnored private var loading: RefPhotoSource?
    /// Bumped whenever an index is read: photo views ask again then.
    private(set) var revision = 0
    nonisolated private static let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "PlantID")
    /// NSCache is thread-safe; the box only tells Swift so.
    nonisolated private final class Cache: @unchecked Sendable {
        let images: NSCache<NSString, UIImage> = {
            let c = NSCache<NSString, UIImage>()
            c.countLimit = 80   // Identify and a Plants list may both show them
            return c
        }()
    }
    nonisolated private static let cache = Cache()

    /// The photos on this device, if any: the pack's, as the store found
    /// them (each file opened when it is shown, never the whole folder
    /// staged: `PackFiles`), or a developer's folder.
    static func locate(packs: PackStore) -> RefPhotoSource? {
        #if DEBUG
        if let dir = UserDefaults.standard.string(forKey: "refPhotosDir"), !dir.isEmpty {
            return RefPhotoSource(folder: URL(filePath: dir, directoryHint: .isDirectory))
        }
        if case let .debugDirectory(data) = packs.mode {
            return RefPhotoFiles.staged(in: data).lazy.compactMap(RefPhotoSource.init(folder:)).first
        }
        #endif
        return packs.refPhotos
    }

    /// Reads the index when the pack is new (cheap when unchanged); forgets
    /// it when the pack is gone, so no view points at missing files.
    func use(packs: PackStore) {
        guard let dir = Self.locate(packs: packs) else {
            if source != nil || loading != nil { forget() }
            return
        }
        guard dir != source, dir != loading else { return }
        loading = dir
        Task {
            // decoded and keyed off the main thread (~18k photos; read at launch now)
            let read: (PlantIDRefIndex, [Int: PlantIDRefIndex.Photo], [Int: PlantIDRefIndex.Photo])? =
                await Task.detached(priority: .utility) {
                    do {
                        let d = try JSONDecoder().decode(PlantIDRefIndex.self, from: dir.data(RefPhotoFiles.index))
                        var c: [Int: PlantIDRefIndex.Photo] = [:]
                        var g: [Int: PlantIDRefIndex.Photo] = [:]
                        for p in d.photos.values {
                            if let u = p.u { c[u] = p }
                            for id in p.un ?? [] { g[id] = p }
                        }
                        return (d, c, g)
                    } catch {
                        Self.logger.error("refphotos index unreadable: \(String(describing: error), privacy: .public)")
                        return nil
                    }
                }.value
            guard loading == dir else { return }   // forgotten (or another version) meanwhile
            loading = nil
            guard let read else { return }
            let (decoded, c, g) = read
            byClass = c
            byPlant = g
            byName = decoded.photos
            count = decoded.photos.count
            built = decoded.built
            source = dir
            Self.cache.images.removeAllObjects()   // the same names in a new version
            revision += 1
            Self.logger.info("refphotos: \(decoded.photos.count) photos (\(dir.id, privacy: .public))")
        }
    }

    private func forget() {
        Self.logger.info("refphotos: gone, index forgotten")
        loading = nil
        source = nil
        byClass = [:]
        byName = [:]
        byPlant = [:]
        count = 0
        built = nil
        Self.cache.images.removeAllObjects()
    }

    /// The reference photo of class `label`: by index (= the v2-labels row;
    /// a Tasmanian row's display name may differ from the index's key),
    /// else by name. The DEBUG fake identifier's labels aren't the pack's
    /// rows: by name only.
    func photo(for label: Int, name: String?) -> PlantIDRefPhoto? {
        guard let source else { return nil }
        var byIndex = byClass[label]
        #if DEBUG
        if !(UserDefaults.standard.string(forKey: "plantIDFake") ?? "").isEmpty { byIndex = nil }
        #endif
        guard let p = byIndex ?? name.flatMap({ byName[$0] }) else { return nil }
        return PlantIDRefPhoto(file: p.file, source: source, attribution: p.attribution,
                               caption: p.caption.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// The reference photo standing in for a guide plant without a photo of
    /// its own on the device: by the profile id the index names (the
    /// identifier's own UN match), else by the plant's name, else by its
    /// species (a subspecies profile shows its species' photo, as Identify
    /// does).
    func photo(forPlant plant: Plant) -> PlantIDRefPhoto? {
        guard let source else { return nil }
        var bySpecies: String?
        var found = byPlant[plant.id] ?? byName[plant.name]
        if found == nil, let species = plant.species, species != plant.name, let p = byName[species] {
            found = p
            bySpecies = species
        }
        guard let p = found else { return nil }
        return PlantIDRefPhoto(file: p.file, source: source, attribution: p.attribution,
                               caption: p.caption.flatMap { $0.isEmpty ? nil : $0 }, matchedSpecies: bySpecies)
    }

    /// The index is read (the pack is on the device).
    var available: Bool { source != nil }

    /// The photo decoded at `pixels` on its long edge (ImageIO thumbnail:
    /// AVIF or JPEG), off the main thread, cached; nil when it can't be
    /// decoded (the reason is logged, category RefPhotos) or didn't decode
    /// in time — the view then sets the name as a plate, never a blank box.
    nonisolated static func image(_ photo: PlantIDRefPhoto, pixels: Int) async -> UIImage? {
        let name = "\(photo.file)@\(pixels)"
        if let hit = cache.images.object(forKey: name as NSString) { return hit }
        let made = await RefPhotoDecoder.lane.run(file: photo.file) {
            let key = name as NSString
            if let hit = cache.images.object(forKey: key) { return hit }
            let img = RefPhotoDecoder.decode(photo, pixels: pixels)
            // a late answer (after the lane's timeout) still fills the cache
            if let img { cache.images.setObject(img, forKey: key) }
            return img
        }
        return made
    }
}

/// ImageIO decoding of the reference photos, from the file's bytes, with
/// the evidence logged on a failure: what ImageIO made of the file, how
/// long it took. (2026-11-06: photos stayed grey on an iPhone while the
/// pack was arriving and the model loading; fine after a reopen — hence the
/// view's retries and the index revision.)
nonisolated enum RefPhotoDecoder {
    static let log = Logger(subsystem: "org.gruenschloss.izzymap", category: "RefPhotos")

    /// One decode, described.
    struct Attempt: Sendable {
        var bytes: Int?
        var readError: String?
        var sourceCreated = false
        var type: String?
        var status: String?
        var count = 0
        var header: String?     // pixel size from the properties (no decode)
        var thumb: String?      // thumbnail size, or nil = failed
        var full: String?       // full decode size (only tried when the thumbnail failed)
        var ms = 0.0

        var ok: Bool { thumb != nil || full != nil }

        var line: String {
            var parts: [String] = []
            if let readError { return "read failed: \(readError)" }
            parts.append("read \(bytes.map(String.init) ?? "?") B")
            parts.append(sourceCreated ? "source yes" : "source NIL")
            if sourceCreated {
                parts.append(type ?? "type nil")
                parts.append("status \(status ?? "?")")
                parts.append("\(count) image\(count == 1 ? "" : "s")")
                parts.append("header \(header ?? "none")")
                parts.append("thumb \(thumb ?? "NIL")")
                if let full { parts.append("full \(full)") }
            }
            parts.append(String(format: "%.0f ms", ms))
            return parts.joined(separator: " · ")
        }
    }

    /// The photo at `pixels`; a failure is logged with what ImageIO said.
    static func decode(_ photo: PlantIDRefPhoto, pixels: Int) -> UIImage? {
        let (img, a) = attempt(photo, pixels: pixels)
        if let img { return UIImage(cgImage: img) }
        log.error("refphoto \(photo.file, privacy: .public) failed: \(a.line, privacy: .public)")
        return nil
    }

    /// The thumbnail (ImageIO scales while decoding), else the whole image
    /// (the photos are ≤ 512 px).
    private static func attempt(_ photo: PlantIDRefPhoto, pixels: Int) -> (CGImage?, Attempt) {
        var a = Attempt()
        let t0 = ContinuousClock.now
        func done(_ img: CGImage?) -> (CGImage?, Attempt) {
            a.ms = (ContinuousClock.now - t0) / .milliseconds(1)
            return (img, a)
        }
        let data: Data
        do {
            data = try photo.source.data(photo.file)
        } catch {
            let ns = error as NSError
            a.readError = "\(ns.domain) \(ns.code)\((ns.userInfo[NSUnderlyingErrorKey] as? NSError).map { " (\($0.domain) \($0.code))" } ?? "")"
            return done(nil)
        }
        a.bytes = data.count
        let hint: [CFString: Any] = [kCGImageSourceTypeIdentifierHint: photo.file.lowercased().hasSuffix(".avif") ? "public.avif" : "public.jpeg"]
        let src = CGImageSourceCreateWithData(data as CFData, hint as CFDictionary)
        guard let src else { return done(nil) }
        a.sourceCreated = true
        a.type = CGImageSourceGetType(src) as String?
        a.status = statusName(CGImageSourceGetStatus(src))
        a.count = CGImageSourceGetCount(src)
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
            a.header = "\(w)×\(h)"
        }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(pixels, 64)]
        let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        a.thumb = thumb.map { "\($0.width)×\($0.height)" }
        var full: CGImage?
        if thumb == nil {
            full = CGImageSourceCreateImageAtIndex(src, 0, nil)
            a.full = full.map { "\($0.width)×\($0.height)" } ?? "NIL"
            if full == nil { a.status = "\(a.status ?? "?") → index \(statusName(CGImageSourceGetStatusAtIndex(src, 0)))" }
        }
        return done(thumb ?? full)
    }

    static func statusName(_ s: CGImageSourceStatus) -> String {
        switch s {
        case .statusComplete: "complete"
        case .statusIncomplete: "incomplete"
        case .statusReadingHeader: "readingHeader"
        case .statusUnknownType: "unknownType"
        case .statusInvalidData: "invalidData"
        case .statusUnexpectedEOF: "unexpectedEOF"
        @unknown default: "raw \(s.rawValue)"
        }
    }

    /// The decode lane: one decode at a time on a queue of its own, never
    /// on Swift's cooperative pool — a screenful of decodes parked there
    /// stalled in the simulator (none returned within 20 s, CPU idle;
    /// 2026-11-06). A decode that doesn't answer within `timeout` gives
    /// nil (the view tries again later) and the lane moves to a fresh
    /// queue, so one stuck decode can't keep every later photo blank.
    /// While three decodes are stuck the lane answers nil at once rather
    /// than strand more threads; each stuck decode that finally returns
    /// frees its place again (2026-11-07: the lane used to give up for the
    /// rest of the session, leaving every photo a name plate until relaunch).
    static let lane = Lane()

    final class Lane: @unchecked Sendable {
        private let lock = NSLock()
        private var queue = DispatchQueue(label: "org.gruenschloss.izzymap.refphotos", qos: .userInitiated)
        private var generation = 0
        private var stuck = 0
        let timeout: TimeInterval
        static let maxStuck = 3

        init(timeout: TimeInterval = 5) { self.timeout = timeout }

        private func snapshot() -> (DispatchQueue, Int, Bool) {
            lock.lock()
            defer { lock.unlock() }
            return (queue, generation, stuck >= Self.maxStuck)
        }

        /// Decodes stuck right now (Diagnostics, tests).
        var stuckNow: Int {
            lock.lock()
            defer { lock.unlock() }
            return stuck
        }

        func run(file: String, _ work: @escaping @Sendable () -> UIImage?) async -> UIImage? {
            let (q, gen, full) = snapshot()
            if full { return nil }
            return await withCheckedContinuation { (k: CheckedContinuation<UIImage?, Never>) in
                let once = Once(k)
                let call = Call()
                q.async {
                    // its caller already got nil (a timeout while this waited
                    // behind a stuck decode): a backlog decode nobody awaits
                    self.lock.lock()
                    let wanted = !once.answered
                    call.started = wanted
                    self.lock.unlock()
                    guard wanted else { return }
                    let img = work()
                    once.resume(img)
                    self.lock.lock()
                    call.done = true
                    let freed = call.stuck
                    if freed { self.stuck -= 1 }
                    let n = self.stuck
                    self.lock.unlock()
                    if freed { RefPhotoDecoder.log.notice("refphoto \(file, privacy: .public): stuck decode returned (\(n) still stuck)") }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + self.timeout) {
                    // claimed before the bookkeeping, answered after it: a
                    // caller that sees nil sees the lane's new state too
                    guard let k = once.take() else { return }
                    self.lock.lock()
                    var replaced = false
                    // stuck = running and not returned (a decode that only
                    // waited in the queue isn't); its queue, if still the
                    // lane's, is replaced
                    if call.started, !call.done {
                        self.stuck += 1
                        call.stuck = true
                        if self.generation == gen {
                            self.generation += 1
                            self.queue = DispatchQueue(label: "org.gruenschloss.izzymap.refphotos.\(self.generation)", qos: .userInitiated)
                            replaced = true
                        }
                    }
                    let n = self.stuck
                    self.lock.unlock()
                    k.resume(returning: nil)
                    RefPhotoDecoder.log.error("refphoto \(file, privacy: .public): no answer within \(Int(self.timeout)) s\(replaced ? " — decode queue replaced (\(n) stuck)" : "", privacy: .public)")
                }
            }
        }

        /// One decode's state, read and written under the lane's lock.
        private final class Call: @unchecked Sendable {
            var started = false
            var done = false
            var stuck = false
        }
    }

    /// Resumes a continuation once; true for the call that did.
    final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var k: CheckedContinuation<UIImage?, Never>?
        init(_ k: CheckedContinuation<UIImage?, Never>) { self.k = k }
        @discardableResult func resume(_ v: UIImage?) -> Bool {
            let k = take()
            k?.resume(returning: v)
            return k != nil
        }

        /// Whether it was resumed (or taken) already.
        var answered: Bool {
            lock.lock()
            defer { lock.unlock() }
            return k == nil
        }

        /// The continuation, for the one caller that gets it (who must resume it).
        func take() -> CheckedContinuation<UIImage?, Never>? {
            lock.lock()
            defer { lock.unlock() }
            let k = self.k
            self.k = nil
            return k
        }
    }
}

/// A reference photo, square-filled at `side`, drawn once it is decoded; a
/// stand-in's caption ("Herbarium specimen") over its lower edge from
/// tile size up (a list thumbnail is too small to carry it).
private struct PhotoRequest: Equatable {
    let file: String
    let revision: Int
}

struct RefPhotoImage: View {
    let photo: PlantIDRefPhoto
    let side: CGFloat
    var showsCaption = true
    /// The class, for the name plate shown when the photo can't be decoded.
    var label: PlantIDLabel?
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false
    /// The request `image` belongs to (a re-appear doesn't fade it in again).
    @State private var loaded: PhotoRequest?

    var body: some View {
        ZStack {
            if failed {
                NamePlate(label: label, side: side, reason: .failed)
            } else {
                Rectangle().fill(Color(uiColor: .tertiarySystemFill))
            }
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            if showsCaption, side >= 80, !failed, let caption = photo.caption {
                PhotoTag(text: caption, compact: side < 140)
            }
        }
        // again for a new index (a pack update); a failed decode is retried
        // (RefPhotoLoad) and the photo replaces the plate when it comes
        .task(id: PhotoRequest(file: photo.file, revision: PlantIDRefPhotos.shared.revision)) {
            let key = PhotoRequest(file: photo.file, revision: PlantIDRefPhotos.shared.revision)
            if image != nil, loaded == key { return }
            image = nil
            failed = false
            await RefPhotoLoad.run(photo, pixels: Int(side * scale)) { img in
                if img != nil { loaded = key }
                withAnimation(.easeOut(duration: 0.2)) {
                    image = img
                    failed = img == nil
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Loading one reference photo for a view: a failed decode is tried twice
/// more within seconds (one that timed out behind a busy moment), then
/// `settle(nil)` lets the view show what stands in, and later tries go on
/// while the view lives (a decode lane full of stuck decodes frees up) —
/// the photo replaces the stand-in when it comes.
enum RefPhotoLoad {
    static func run(_ photo: PlantIDRefPhoto, pixels: Int, settle: (UIImage?) -> Void) async {
        var settled = false
        for pause in [0, 1, 3, 10, 30, 60, 120] {
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
            guard !Task.isCancelled else { return }
            if let img = await PlantIDRefPhotos.image(photo, pixels: pixels) {
                guard !Task.isCancelled else { return }
                settle(img)
                return
            }
            guard !Task.isCancelled else { return }
            if !settled, pause == 3 {
                settled = true
                settle(nil)
            }
        }
    }
}

/// Small white text on a dark band over a photo's corner ("Your photo",
/// "Herbarium specimen").
struct PhotoTag: View {
    let text: String
    var compact = false

    var body: some View {
        Text(text)
            .font(compact ? .system(size: 10, weight: .semibold) : .caption2.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, compact ? 4 : 6)
            .padding(.vertical, compact ? 2 : 3)
            .background(.black.opacity(0.5))
            .padding(compact ? 4 : 8)
            .accessibilityIdentifier("plant-id-ref-caption")
    }
}

/// The credit under a reference photo (CC BY / BY-NC, APII: LICENSING.md):
/// always complete — author, licence and source — however many lines.
struct RefPhotoCredit: View {
    let photo: PlantIDRefPhoto

    var body: some View {
        Text(photo.attribution)
            .font(.caption2)
            .foregroundStyle(DesignColor.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("plant-id-ref-credit")
    }
}
