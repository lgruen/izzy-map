import Foundation
import Testing
@testable import IzzyMap

/// The pack table (mirrors pipeline/asset_packs.json; build_packs.py checks
/// the other direction) and the store's non-Background-Assets modes.
@MainActor
struct PackTests {
    @Test func everyArchiveIsInExactlyOnePack() {
        for archive in Archive.allCases {
            #expect(Pack.allCases.filter { $0.archives.contains(archive) }.count == 1, "\(archive)")
            #expect(archive.pack.archives.contains(archive))
        }
    }

    @Test func idsAndPoliciesMatchThePlan() {
        #expect(Pack.vector.archives == [.tasveg, .geology, .pre1750])
        #expect(Pack.vector.policy == .essential)
        #expect([Pack.topo, .relief, .plantid].allSatisfy { $0.policy == .prefetch })
        #expect([Pack.aerial, .tasmap].allSatisfy { $0.policy == .onDemand })
        // one season pack per season, id "season-YYYY" like the style source
        for season in Season.all {
            #expect(season.archive.pack.rawValue == season.sourceID)
            #expect(season.archive.pack.policy == .onDemand)
        }
        #expect(Pack.allCases.filter(\.isRemovable).count == 9)
    }

    /// Every device gets the encoder of its own chip and no other; a chip
    /// without one can't identify, and Identify says so.
    @Test func eachChipHasItsOwnEncoder() {
        #expect(Pack.encoder == .encoderH17p)   // the simulator stands in for a 16e
        #expect(Pack.allCases.filter(\.isEncoder) == [.encoderH17p])
        #expect(Pack.encoder(chip: "h19p") == .encoderH19p)
        #expect(Pack.encoder(chip: "h20p") == nil && Pack.encoder(chip: nil) == nil)
        #expect(EncoderFiles.asset(in: URL(filePath: "/x/encoder-h18p")).lastPathComponent == "PlantEncoder-w8.h18p.aimodelc")
        #expect(PlantIDModelPresence.of(hasSource: false, resolved: true, chip: "h20p") == .unsupported(chip: "h20p"))
        #expect(CoreArrival.core.contains(.encoderH17p))
    }

    /// Core AI may end the process while preparing: the next launch leaves
    /// that model alone, a new one gets its try.
    @Test func anUnfinishedPreparationIsNotRepeated() throws {
        let defaults = try #require(UserDefaults(suiteName: "preparation-test"))
        defaults.removePersistentDomain(forName: "preparation-test")
        #expect(PlantIDPreparation.begin("a", defaults))
        #expect(!PlantIDPreparation.begin("a", defaults))
        #expect(PlantIDPreparation.begin("b", defaults))
        PlantIDPreparation.end(defaults)
        #expect(PlantIDPreparation.begin("b", defaults))
        defaults.removePersistentDomain(forName: "preparation-test")
    }

    /// An app update moves the app's folder: the model is tried again there,
    /// and a prepared copy that doesn't load is replaced once, not each time.
    @Test func aMovedModelIsTriedAgainAndRenewedOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "encoder-place-test"))
        defaults.removePersistentDomain(forName: "encoder-place-test")
        let before = URL(filePath: "/a/encoder"), after = URL(filePath: "/b/encoder")
        #expect(!EncoderPlace.hasLoaded(before, defaults) && EncoderPlace.mayRenew(before, defaults))
        EncoderPlace.noteLoaded(before, defaults)
        #expect(EncoderPlace.hasLoaded(before, defaults) && !EncoderPlace.hasLoaded(after, defaults))
        EncoderPlace.noteRenewed(after, defaults)
        #expect(!EncoderPlace.mayRenew(after, defaults) && EncoderPlace.mayRenew(before, defaults))
        EncoderPlace.noteLoaded(after, defaults)
        #expect(EncoderPlace.mayRenew(after, defaults))
        defaults.removePersistentDomain(forName: "encoder-place-test")
    }

    /// Diagnostics says why the model didn't load, in the system's words.
    @Test func aFailedLoadIsKeptForDiagnostics() throws {
        let defaults = try #require(UserDefaults(suiteName: "load-failure-test"))
        defaults.removePersistentDomain(forName: "load-failure-test")
        #expect(PlantIDLoadLog.lastFailure(defaults) == nil)
        PlantIDLoadLog.recordFailure(PlantIDFailure.model("AIModelError 3"), stage: "loading", defaults)
        let line = try #require(PlantIDLoadLog.lastFailure(defaults))
        #expect(line.hasPrefix("loading: ") && line.contains("AIModelError 3") && line.contains("iOS"))
        defaults.removePersistentDomain(forName: "load-failure-test")
    }

    @Test func fileNamesAreUniqueInTheSharedNamespace() {
        let names = Archive.allCases.map(\.fileName)
        #expect(Set(names).count == names.count)
    }

    @Test func aFixedStoreReportsWhatItHolds() {
        let store = PackStore(fixed: StyleBuilderTests.location([.tasveg, .geology, .pre1750, .season2021]))
        #expect(store.mode == .fixed)
        #expect(store.state(.vector) == .installed)
        #expect(store.state(.season2021) == .installed)
        #expect(store.state(.topo) == .notInstalled)
        // plant ID has no map archives: never "installed" from a directory
        #expect(store.state(.plantid) == .notInstalled)
        // fetch/remove are Background Assets only
        store.fetch(.aerial)
        #expect(store.state(.aerial) == .notInstalled)
    }

    @Test func aPartialVectorPackIsNotInstalled() {
        let store = PackStore(fixed: StyleBuilderTests.location([.tasveg]))
        #expect(store.state(.vector) == .notInstalled)
        #expect(store.location.url(for: .tasveg) != nil)
    }

    @Test func modelsReadTheStoresArchives() {
        let model = AppModel(data: StyleBuilderTests.location([.topo]), tables: StyleBuilderTests.tables)
        #expect(model.data.url(for: .topo) != nil)
        #expect(model.data.url(for: .tasveg) == nil)
    }
}
