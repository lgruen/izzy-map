import Foundation
import IzzyKit
import Testing
@testable import IzzyMap

/// How the packs' files are reached (`PackFiles`): cloned from their
/// descriptors, else `url(for:)`, else copied. Over `FakePackSystem`, whose
/// `directory` is the system's own folder and whose file calls are scripted.
@MainActor
@Suite(.serialized)
struct PackFilesTests {
    /// The system's folder, the app's, and the fake between them.
    private struct World {
        let system: URL
        let root: URL
        let defaults = UserDefaults(suiteName: "PackFilesTests-\(UUID().uuidString)")!

        init() throws {
            let dir = FileManager.default.temporaryDirectory.appending(path: "packfiles-\(UUID().uuidString)", directoryHint: .isDirectory)
            system = dir.appending(path: "system", directoryHint: .isDirectory)
            root = dir.appending(path: "ours", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
            for archive in Pack.vector.archives + [.topo, .relief, .aerial] {
                _ = try PackRepairTests.pmtiles(system.appending(path: archive.fileName))
            }
            _ = try PackRepairTests.plantID(in: system)
        }

        /// A launch: a new `PackFiles` over the same folders.
        @MainActor func fake(_ installed: Set<Pack>, _ change: (inout FakePackSystem.FileAccess) -> Void = { _ in }) -> FakePackSystem {
            let fake = FakePackSystem(installed: installed, seconds: 0.05, directory: system, returnDelay: 0.05, files: PackFiles(root: root))
            fake.setAccess(change)
            return fake
        }

        @MainActor func store(_ fake: FakePackSystem) async -> PackStore {
            await PackStore.testing(system: fake, defaults: defaults, tuning: PackRepairTests.tuning)
        }

        /// The folders made for `pack`, finished or not.
        func folders(_ pack: Pack) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: pack.rawValue).path(percentEncoded: false))) ?? []).sorted()
        }
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < end else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    private func isOurs(_ url: URL?, _ w: World) -> Bool {
        url?.standardizedFileURL.path.hasPrefix(w.root.standardizedFileURL.path) == true
    }

    private let maps: Set<Pack> = [.vector, .topo]
    private let everything: Set<Pack> = [.vector, .topo, .plantid, .encoderH17p]

    @Test func clonesOnceAndReusesThemOnTheNextLaunch() async throws {
        let w = try World()
        let first = w.fake(everything)
        let found = first.resolve()
        #expect(found.installed == everything)
        #expect(everything.allSatisfy { found.access[$0]?.route == .clone && found.access[$0]?.reused == false })
        for archive in Pack.vector.archives + [.topo] {
            let url = try #require(found.location.url(for: archive))
            #expect(isOurs(url, w))
            #expect(try Data(contentsOf: url) == Data(contentsOf: w.system.appending(path: archive.fileName)))
        }
        // the folder names Core AI's file and the tables are found by
        let encoder = try #require(found.folders[.encoderH17p])
        #expect(encoder.lastPathComponent == "encoder-h17p")
        #expect(FileManager.default.fileExists(atPath: EncoderFiles.asset(in: encoder).appending(path: "main-h17p.mlirb").path(percentEncoded: false)))
        #expect(found.plantID?.lastPathComponent == PlantIDFiles.folder)
        // the date too: "prepared already" and "checked already" go by it
        func date(_ url: URL) -> Date? { try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.modificationDate] as? Date }
        #expect(date(encoder.appending(path: EncoderFiles.manifest)) == date(w.system.appending(path: "encoder-h17p/manifest.json")))
        #expect(first.urlCalls.isEmpty)
        let excluded = try w.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)

        let second = w.fake(everything)
        let again = second.resolve()
        #expect(again.installed == everything && again.location == found.location)
        #expect(second.clones.isEmpty && second.urlCalls.isEmpty)
        #expect(again.access[.topo]?.reused == true)
    }

    @Test func refusedCloneFallsBackToTheSystemsURL() async throws {
        let w = try World()
        let fake = w.fake(everything) { $0.cloneErrno = EPERM }
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(everything.allSatisfy { store.state($0).isInstalled })
        #expect(store.location.url(for: .topo)?.path == w.system.appending(path: Archive.topo.fileName).path)
        #expect(store.lastFound?.access[.topo]?.route == .url)
        #expect(store.lastFound?.access[.topo]?.cloneErrno == EPERM)
        // neither is asked again while the files stay readable
        let (clones, urls) = (fake.clones.count, fake.urlCalls.count)
        await store.resync()
        #expect(fake.clones.count == clones && fake.urlCalls.count == urls)
        // nothing half-made is left
        #expect(w.folders(.topo).isEmpty)
        // url(for:) begins to throw: what it gave out is still readable
        fake.setAccess { $0.urls = false }
        await store.resync()
        #expect(everything.allSatisfy { store.state($0).isInstalled })
    }

    @Test func bothRefusedCopiesInTheBackground() async throws {
        let w = try World()
        let fake = w.fake(everything) { $0.cloneErrno = EPERM; $0.urls = false; $0.free = 100_000_000_000 }
        let look = fake.resolve()
        #expect(look.needsCopy == everything && look.installed.isEmpty)
        #expect(fake.copies.isEmpty, "a look never copies")
        let store = await w.store(w.fake(everything) { $0.cloneErrno = EPERM; $0.urls = false; $0.free = 100_000_000_000 })
        defer { store.shutdown() }
        // meanwhile: downloaded, getting ready — not failed, not 100 %
        #expect(everything.allSatisfy { store.state($0).isInstalled || store.state($0).isFinishing })
        #expect(await eventually { everything.allSatisfy { store.state($0).isInstalled } })
        #expect(store.lastFound?.access[.topo]?.route == .copy)
        let url = try #require(store.location.url(for: .topo))
        #expect(isOurs(url, w))
        #expect(try Data(contentsOf: url) == Data(contentsOf: w.system.appending(path: Archive.topo.fileName)))
        #expect(store.unusable.isEmpty && store.errorLog.isEmpty)
        // counted twice: it is there twice
        let storage = StorageModel(packs: store, trees: nil)
        storage.refreshPacks()
        #expect(storage.packBytes[.topo] == 2 * PackSizes.installed(.topo, location: store.location))
        // the next launch uses the copy
        let next = w.fake(everything) { $0.cloneErrno = EPERM; $0.urls = false }
        #expect(next.resolve().installed == everything && next.copies.isEmpty)
    }

    /// The same version under another identity is not copied again and again.
    @Test func aVersionIsCopiedOncePerLaunch() async throws {
        let w = try World()
        let fake = w.fake([.topo]) { $0.cloneErrno = EPERM; $0.urls = false }
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(await eventually { store.state(.topo).isInstalled })
        let source = w.system.appending(path: Archive.topo.fileName), bytes = try Data(contentsOf: source)
        try FileManager.default.removeItem(at: source)
        try bytes.write(to: source)
        await store.resync()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(store.state(.topo).isInstalled && fake.copies.count == 1)
    }

    @Test func noSpaceForTheCopySaysSoAndCopiesOnceThereIs() async throws {
        let w = try World()
        let fake = w.fake([.topo]) { $0.cloneErrno = EPERM; $0.urls = false; $0.free = 400_000_000 }
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(store.state(.topo) == .failed(PackStore.noSpace))
        guard case let .noSpace(short)? = store.unusable[.topo] else { Issue.record("\(store.unusable)"); return }
        #expect(short > 100_000_000 && short < 101_000_000)
        #expect(fake.copies.isEmpty)
        let storage = StorageModel(packs: store, trees: nil)
        #expect(storage.unusableNote?.contains("Free up at least") == true)
        #expect(storage.unusableNote?.contains("install") == false)
        #expect(!storage.status(.topo).offersGet)
        fake.setAccess { $0.free = 100_000_000_000 }
        await store.resync()
        #expect(await eventually { store.state(.topo).isInstalled })
        #expect(store.unusable.isEmpty)
        #expect(fake.calls.isEmpty, "nothing asked of the system")
    }

    /// Ran out of space part-way: said as such, nothing half-made kept.
    @Test func copyThatRunsOutOfSpaceIsNotRepeated() async throws {
        let w = try World()
        let fake = w.fake([.topo]) { $0.cloneErrno = EPERM; $0.urls = false; $0.copyErrno = ENOSPC; $0.free = 100_000_000_000 }
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(await eventually { store.state(.topo) == .failed(PackStore.noSpace) })
        await store.resync()
        #expect(fake.copies.count == 1 && store.copying == nil)
        #expect(w.folders(.topo).isEmpty)
    }

    @Test func newVersionReplacesTheCloneAndTheOldOneGoesAtTheNextLaunch() async throws {
        let w = try World()
        let fake = w.fake(maps)
        let store = await w.store(fake)
        defer { store.shutdown() }
        let old = try #require(store.location.url(for: .topo)), vector = store.location.url(for: .tasveg)
        let source = w.system.appending(path: Archive.topo.fileName)
        try FileManager.default.removeItem(at: source)
        let writer = try PMTilesWriter(destination: source, tileType: .png)
        for x in 0 ..< 9 { try writer.add(z: 8, x: x, y: 90, data: Data(repeating: 7, count: 500 + x)) }
        _ = try writer.finish(name: "new", attribution: "t", metadata: [:])
        fake.setAccess { $0.versions[.topo] = 2 }
        await store.resync()
        let new = try #require(store.location.url(for: .topo))
        #expect(new != old && store.state(.topo).isInstalled)
        #expect(try Data(contentsOf: new) == Data(contentsOf: source))
        #expect(store.location.url(for: .tasveg) == vector)
        // MapLibre may still read the old one in this process
        #expect(FileManager.default.fileExists(atPath: old.path(percentEncoded: false)))
        #expect(w.folders(.topo).count == 2)
        _ = w.fake(maps) { $0.versions[.topo] = 2 }.resolve()
        #expect(w.folders(.topo).count == 1)
        #expect(FileManager.default.fileExists(atPath: new.path(percentEncoded: false)))
    }

    /// A new version that can't be reached: the old one goes on serving.
    @Test func newVersionOutOfReachKeepsTheOldOne() async throws {
        let w = try World()
        let first = w.fake([.topo]).resolve()
        let source = w.system.appending(path: Archive.topo.fileName)
        try FileManager.default.removeItem(at: source)
        _ = try PackRepairTests.pmtiles(source)
        let fake = w.fake([.topo]) { $0.versions[.topo] = 2; $0.cloneErrno = EPERM; $0.urls = false; $0.free = 0 }
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(store.state(.topo).isInstalled && store.unusable.isEmpty)
        #expect(store.location == first.location)
        #expect(store.lastFound?.access[.topo]?.isOlder == true)
    }

    @Test func halfMadeFolderFromACrashIsNeverUsed() async throws {
        let w = try World()
        _ = w.fake([.topo]).resolve()
        let name = try #require(w.folders(.topo).first)
        let home = w.root.appending(path: Pack.topo.rawValue, directoryHint: .isDirectory)
        // killed while making it: a temporary folder; and (not by us) a
        // finished one whose file was cut short
        try FileManager.default.createDirectory(at: home.appending(path: ".tmp-crash"), withIntermediateDirectories: true)
        try Data([1]).write(to: home.appending(path: ".tmp-crash/\(Archive.topo.fileName)"))
        try Data([1]).write(to: home.appending(path: "\(name)/\(Archive.topo.fileName)"))
        let fake = w.fake([.topo])
        let found = fake.resolve()
        #expect(fake.clones == [Archive.topo.fileName])
        let url = try #require(found.location.url(for: .topo))
        #expect(try Data(contentsOf: url) == Data(contentsOf: w.system.appending(path: Archive.topo.fileName)))
        #expect(w.folders(.topo) == [name])
        // with nothing reachable, a temporary folder is no last resort
        try FileManager.default.removeItem(at: home.appending(path: name))
        try FileManager.default.createDirectory(at: home.appending(path: ".tmp-crash"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: w.system.appending(path: Archive.topo.fileName), to: home.appending(path: ".tmp-crash/\(Archive.topo.fileName)"))
        let none = w.fake([.topo]) { $0.opens = false; $0.urls = false }.resolve()
        #expect(none.installed.isEmpty && none.blocked == [.topo])
    }

    /// 2026-12-28 (and 2026-11-08) on an iPhone: a new pack arrives and
    /// `url(for:)` throws for all of them. Every pack stays installed and the
    /// new one opens, in this launch and the next.
    @Test func refusedURLsAfterANewPackLeaveEveryPackInstalled() async throws {
        let w = try World()
        let fake = w.fake([.vector, .topo, .plantid])
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(store.state(.topo).isInstalled && store.encoderDirectory == nil)
        fake.setAccess { $0.urls = false }
        fake.finish(.encoderH17p)
        #expect(await eventually { store.state(.encoderH17p).isInstalled })
        #expect(store.encoderDirectory != nil)
        try? await Task.sleep(for: .milliseconds(400))   // past `blockedAfter`
        await store.resync()
        #expect(everything.allSatisfy { store.state($0).isInstalled })
        #expect(store.unusable.isEmpty && fake.calls.isEmpty)
        // a build that never cloned (its first launch comes after the fault)
        let fresh = FakePackSystem(installed: everything, directory: w.system, files: PackFiles(root: w.root.appending(path: "fresh")))
        fresh.setAccess { $0.urls = false }
        #expect(fresh.resolve().installed == everything)
    }

    /// Only when every way fails is a pack given up, and never removed.
    @Test func everyWayRefusedIsBlockedAndNothingIsRemoved() async throws {
        let w = try World()
        let fake = w.fake([.topo]) { $0.opens = false; $0.urls = false }
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(store.state(.topo).isUnreadable)
        #expect(StorageModel(packs: store, trees: nil).status(.topo) == .unreadable)
        #expect(await eventually { store.unusable[.topo] == .blocked })
        #expect(fake.calls.isEmpty)
        // it opens again
        fake.setAccess { $0.opens = true }
        await store.resync()
        #expect(store.state(.topo).isInstalled && store.unusable.isEmpty)
    }

    /// "Try Again" looks again and downloads nothing.
    @Test func tryAgainOpensWithoutADownload() async throws {
        let w = try World()
        let fake = w.fake([.topo]) { $0.opens = false; $0.urls = false }
        let store = await PackStore.testing(system: fake, defaults: w.defaults, tuning: PackQueueTests.tuning)
        defer { store.shutdown() }
        #expect(store.state(.topo).isUnreadable)
        fake.setAccess { $0.opens = true }
        store.openAgain(.topo)
        #expect(store.state(.topo).isFinishing)
        #expect(await eventually { store.state(.topo).isInstalled })
        #expect(fake.requests.isEmpty)
    }

    @Test func removingAPackDeletesItsClone() async throws {
        let w = try World()
        let fake = w.fake([.topo, .aerial])
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(w.folders(.aerial).count == 1)
        await store.remove(.aerial)
        #expect(store.state(.aerial) == .notInstalled && w.folders(.aerial).isEmpty)
        #expect(store.state(.topo).isInstalled && w.folders(.topo).count == 1)
        // deleted by iOS while the app wasn't running: gone at the next launch
        #expect(w.fake([]).resolve().installed.isEmpty)
        #expect(w.folders(.topo).isEmpty)
    }

    /// A list that names files outside the encoder's folder is not followed.
    @Test func unsafePathsInTheManifestAreNotFollowed() async throws {
        let w = try World()
        let manifest = w.system.appending(path: "encoder-h17p/manifest.json")
        try JSONSerialization.data(withJSONObject: ["encoder": ["files": ["../../../escaped": ["bytes": 1, "sha256": "-"]]]]).write(to: manifest)
        let found = w.fake([.encoderH17p]) { $0.urls = false }.resolve()
        #expect(found.installed.isEmpty)
        #expect(found.access[.encoderH17p]?.openError as? PackFileError == .unsafePath("../../../escaped"))
        #expect(w.folders(.encoderH17p).isEmpty)
    }

    /// The reference photos: installed once the index opens, read one by
    /// one, never staged as a folder.
    @Test func referencePhotosAreReadOneByOne() async throws {
        let w = try World()
        let folder = w.system.appending(path: RefPhotoFiles.folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var photos: [String: Any] = [:]
        for i in 0 ..< 5 {
            try Data(repeating: UInt8(i), count: 50 + i).write(to: folder.appending(path: "p\(i).avif"))
            photos["Species \(i)"] = ["file": "p\(i).avif", "bytes": 50 + i, "attribution": "a"]
        }
        try JSONSerialization.data(withJSONObject: ["photos": photos]).write(to: folder.appending(path: RefPhotoFiles.index))
        let fake = w.fake([.refphotos])
        let store = await w.store(fake)
        defer { store.shutdown() }
        #expect(store.state(.refphotos).isInstalled && store.integrity[.refphotos]?.isConclusive == true)
        let source = try #require(PlantIDRefPhotos.locate(packs: store))
        #expect(try source.data("p3.avif") == Data(repeating: 3, count: 53))
        #expect(throws: PackFileError.notFound("refphotos/none.avif")) { try source.data("none.avif") }
        #expect(fake.urlCalls.isEmpty && fake.clones.isEmpty && w.folders(.refphotos).isEmpty)
        // the descriptor refused: one file at a time by URL, not the folder
        fake.setAccess { $0.opens = false }
        await store.resync()
        #expect(store.state(.refphotos).isInstalled)
        #expect(try source.data("p1.avif").count == 51)
        #expect(Set(fake.urlCalls) == ["refphotos/index.json", "refphotos/p1.avif"])
    }
}
