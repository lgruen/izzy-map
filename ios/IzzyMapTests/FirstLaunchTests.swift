import Foundation
import IzzyKit
import Testing
@testable import IzzyMap

/// First launch (docs/DESIGN.md §3 "States"): the "Maps downloading" chip, the
/// one-time welcome, and the calm coastline while topo isn't here offline.
@MainActor
struct FirstLaunchTests {
    private func states(_ pairs: [Pack: PackState]) -> [Pack: PackState] {
        var s = Dictionary(uniqueKeysWithValues: Pack.allCases.map { ($0, PackState.notInstalled) })
        s[.encoderH17p] = .installed
        for (k, v) in pairs { s[k] = v }
        return s
    }

    private let sizes: [Pack: Int] = [.vector: 400, .topo: 2000, .relief: 1300, .plantid: 700, .refphotos: 300]

    @Test func nothingToSayWhenTheCorePacksAreHere() {
        let all = states([.vector: .installed, .topo: .installed, .relief: .installed, .plantid: .installed, .refphotos: .installed])
        #expect(CoreArrival.of(states: all, sizes: sizes, resolved: true, canFetch: true, online: true) == nil)
        // on-demand packs never raise the chip
        var more = all
        more[.aerial] = .downloading(0.3)
        #expect(CoreArrival.of(states: more, sizes: sizes, resolved: true, canFetch: true, online: true) == nil)
    }

    /// No encoder for this chip (the iPad): plant ID is never "arriving".
    @Test func withoutAnEncoderPlantIDIsNotAwaited() {
        #expect(CoreArrival.core(encoder: .encoderH17p).contains(.plantid))
        #expect(!CoreArrival.core(encoder: nil).contains(.plantid))
    }

    /// The encoder is a core pack too: without it nothing can be identified.
    @Test func theEncoderAloneIsPlantIDArriving() throws {
        let s = states([.vector: .installed, .topo: .installed, .relief: .installed, .plantid: .installed,
                        .encoderH17p: .downloading(0.5)])
        let arrival = try #require(CoreArrival.of(states: s, sizes: sizes, resolved: true, canFetch: true, online: true))
        #expect(arrival.missing == [.encoderH17p] && arrival.text == "Plant ID downloading · 50\u{00A0}%")
        #expect(arrival.spoken.hasPrefix("Plant identification downloading"))
    }

    /// The reference photos never hold up the chip: Identify works without
    /// them; with the model missing too, the chip names plant ID alone.
    @Test func referencePhotosDontHoldUpTheChip() throws {
        let maps = states([.vector: .installed, .topo: .installed, .relief: .installed, .plantid: .installed,
                           .refphotos: .downloading(0.2)])
        #expect(CoreArrival.of(states: maps, sizes: sizes, resolved: true, canFetch: true, online: true) == nil)
        var model = maps
        model[.plantid] = .downloading(0.5)
        let arrival = try #require(CoreArrival.of(states: model, sizes: sizes, resolved: true, canFetch: true, online: true))
        #expect(arrival.missing == [.plantid])
        #expect(arrival.text == "Plant ID downloading · 50\u{00A0}%")
    }

    /// A core pack here but unusable: no Retry (none helps), "Fix" — the
    /// tap opens Storage, which names it.
    @Test func unusableCorePackSaysFixNotRetry() throws {
        let s = states([.vector: .failed(PackStore.blocked), .topo: .installed, .relief: .installed, .plantid: .installed])
        let a = try #require(CoreArrival.of(states: s, sizes: sizes, resolved: true, canFetch: true, online: true, unusable: [.vector]))
        #expect(a.phase == .unusable)
        #expect(a.text == "Maps can’t be opened · Fix")
        let plain = try #require(CoreArrival.of(states: s, sizes: sizes, resolved: true, canFetch: true, online: true))
        #expect(plain.phase == .failed)
    }

    /// Finished but not open yet: never "100 %", never "didn't download".
    @Test func finishedDownloadsSayGettingReady() throws {
        func chip(_ s: [Pack: PackState], preparing: Bool = false) -> CoreArrival? {
            CoreArrival.of(states: s, sizes: sizes, resolved: true, canFetch: true, online: true, preparing: preparing)
        }
        let here = states([.vector: .installed, .topo: .installed, .relief: .installed, .plantid: .installed])
        var s = here
        s[.topo] = .downloading(1)
        #expect(chip(s)?.text == "Maps downloaded, getting ready")
        s[.topo] = .downloading(0.996)
        #expect(chip(s)?.phase == .finishing)
        s[.topo] = .downloading(0.99)
        #expect(chip(s)?.text == "Maps downloading · 99\u{00A0}%")
        // another one still coming: the download goes on
        s[.topo] = .downloading(1)
        s[.relief] = .downloading(nil)
        guard case .arriving? = chip(s)?.phase else { Issue.record("\(String(describing: chip(s)))"); return }
        // here, but its files don't open for now
        s[.relief] = .installed
        s[.topo] = .failed(PackStore.unreadable)
        #expect(chip(s)?.text == "Maps can’t be opened yet · Try Again")
        // everything here; the one-time preparation runs
        #expect(chip(here) == nil)
        #expect(chip(here, preparing: true)?.text == "Plant ID is getting ready")
        #expect(chip(here, preparing: true)?.noun == "Plant ID")
    }

    @Test func nothingToSayBeforeThePacksAreKnownOrWithoutAFetcher() {
        let none = states([:])
        #expect(CoreArrival.of(states: none, sizes: sizes, resolved: false, canFetch: true, online: true) == nil)
        #expect(CoreArrival.of(states: none, sizes: sizes, resolved: true, canFetch: false, online: true) == nil)
    }

    /// The fraction is bytes-weighted over the packs that are DOWNLOADING
    /// only (topo half-way at 2000 + relief at 0.1 of 1300 = 1130 of 3300 =
    /// 34 %): installed, waiting and failed packs never fold in.
    @Test func arrivingIsWeightedByBytes() throws {
        let s = states([.vector: .installed, .topo: .downloading(0.5), .relief: .downloading(0.1), .refphotos: .installed])
        let a = try #require(CoreArrival.of(states: s, sizes: sizes, resolved: true, canFetch: true, online: true))
        guard case let .arriving(f?) = a.phase else { Issue.record("\(a.phase)"); return }
        #expect(abs(f - 1130.0 / 3300) < 1e-9)
        #expect(a.text == "Maps downloading · 34\u{00A0}%")
        #expect(a.missing == [.topo, .relief, .plantid])
        #expect(a.spoken.hasPrefix("The topographic map, relief shading"))
    }

    @Test func waitingAndFailedSayWhatToDo() throws {
        let paused = states([.vector: .installed, .topo: .paused])
        let offline = try #require(CoreArrival.of(states: paused, sizes: sizes, resolved: true, canFetch: true, online: false))
        #expect(offline.phase == .waiting(offline: true))
        #expect(offline.text == "Maps will download when online")
        let byIOS = try #require(CoreArrival.of(states: paused, sizes: sizes, resolved: true, canFetch: true, online: true))
        #expect(byIOS.phase == .waiting(offline: false))
        let failed = try #require(CoreArrival.of(states: states([.vector: .installed, .topo: .failed("x")]),
                                                 sizes: sizes, resolved: true, canFetch: true, online: true))
        #expect(failed.phase == .failed)
        #expect(failed.text.hasSuffix("Retry"))
        // only the plant ID model missing: it says so, not "Maps"
        let model = try #require(CoreArrival.of(states: states([.vector: .installed, .topo: .installed, .relief: .installed,
                                                                .plantid: .downloading(0.5), .refphotos: .installed]),
                                                sizes: sizes, resolved: true, canFetch: true, online: true))
        // its OWN progress: the maps already here don't count
        #expect(model.text == "Plant ID downloading · 50\u{00A0}%")
        // something still moving wins over a failure elsewhere; no figure
        // until a download reports one
        let mixed = states([.vector: .installed, .topo: .failed("x"), .relief: .downloading(nil)])
        let moving = CoreArrival.of(states: mixed, sizes: sizes, resolved: true, canFetch: true, online: true)
        #expect(moving?.phase == .arriving(nil) && moving?.text == "Maps downloading")
    }

    /// Leo's iPhone, 2026-11-04: maps in, plant ID not on the server — the
    /// chip read "Plant ID downloading · 83 %" (the maps' share of the core
    /// bytes) and never moved. Nothing reporting progress shows no figure,
    /// and a pack the App Store doesn't offer raises no chip at all.
    @Test func noPhantomPercentages() throws {
        let maps = [Pack.vector: PackState.installed, .topo: .installed, .relief: .installed, .refphotos: .installed]
        var asked = maps
        asked[.plantid] = .notInstalled
        let queued = try #require(CoreArrival.of(states: states(asked), sizes: sizes, resolved: true, canFetch: true, online: true))
        #expect(queued.phase == .queued && queued.text == "Plant ID waiting to download")
        var unpublished = maps
        unpublished[.plantid] = .unpublished
        #expect(CoreArrival.of(states: states(unpublished), sizes: sizes, resolved: true, canFetch: true, online: true) == nil)
        // the model failing: its own words and a Retry, no figure
        var failed = maps
        failed[.plantid] = .failed("No asset pack with the ID “plantid” was found.")
        let retry = try #require(CoreArrival.of(states: states(failed), sizes: sizes, resolved: true, canFetch: true, online: true))
        #expect(retry.phase == .failed && retry.text == "Plant ID didn’t download · Retry")
        // the model downloading: ITS progress (40 %), not 83 % + its share
        var moving = maps
        moving[.plantid] = .downloading(0.4)
        #expect(CoreArrival.of(states: states(moving), sizes: sizes, resolved: true, canFetch: true, online: true)?.text
            == "Plant ID downloading · 40\u{00A0}%")
        // a failed map beside a downloading model: only the download counts
        var both = states([.vector: .installed, .relief: .installed, .topo: .failed("x"), .plantid: .downloading(0.4)])
        both[.aerial] = .downloading(0.9)
        #expect(CoreArrival.of(states: both, sizes: sizes, resolved: true, canFetch: true, online: true)?.phase == .arriving(0.4))
    }

    /// Seen once: OK, opening Layers or Identify, or a map tap dismiss it
    /// and it stays dismissed for every later window and launch.
    @Test func theWelcomeShowsOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "izzy-welcome-\(UUID().uuidString)"))
        let store = WelcomeStore(defaults: defaults)
        let tables = StyleBuilderTests.bundled
        let model = AppModel(data: StyleBuilderTests.both, tables: tables, welcome: store)
        #expect(model.showsWelcome)
        model.present(.layers)
        #expect(!model.showsWelcome && store.seen)
        #expect(!AppModel(data: StyleBuilderTests.both, tables: tables, welcome: store).showsWelcome)

        let fresh = WelcomeStore(defaults: try #require(UserDefaults(suiteName: "izzy-welcome-\(UUID().uuidString)")))
        let tapped = AppModel(data: StyleBuilderTests.both, tables: tables, welcome: fresh)
        tapped.selectCommunity(code: "DOB", sourceName: nil)
        #expect(!tapped.showsWelcome && fresh.seen)
    }

    /// Offline without the topo pack: a grey coast hairline to z9 under
    /// everything; never when topo is local or can stream.
    @Test func theCoastStandsInForTopoOffline() throws {
        var tables = StyleBuilderTests.bundled
        tables.outline = try #require(try BundledData.inBundle()?.tasmaniaOutline())
        let vectorOnly = StyleBuilderTests.location([.tasveg])
        let offline = StyleBuilder.style(state: .default, data: vectorOnly, tables: tables, online: false)
        let ids = (offline["layers"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        #expect(ids.prefix(2) == ["bg", "coast"])
        let coast = try #require((offline["layers"] as? [[String: Any]])?.first { $0["id"] as? String == "coast" })
        #expect(coast["maxzoom"] as? Double == 9.5)
        for (data, online) in [(vectorOnly, true), (StyleBuilderTests.both, false)] {
            let s = StyleBuilder.style(state: .default, data: data, tables: tables, online: online)
            #expect(!((s["layers"] as? [[String: Any]] ?? []).contains { $0["id"] as? String == "coast" }))
        }
    }
}
