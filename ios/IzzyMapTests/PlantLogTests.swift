import CoreLocation
import Foundation
import IzzyKit
import SwiftData
import Testing
import UIKit
@testable import IzzyMap

/// The plant log on an in-memory store: what is kept and what isn't
/// guessed, her edits, Recently deleted, and the window's map actions.
@MainActor
@Suite struct PlantLogTests {
    private func store(_ clock: DateBox = DateBox()) -> PinStore {
        PinStore.inMemory(defaults: UserDefaults(suiteName: "izzymap-plantlog-\(UUID().uuidString)")!, now: { clock.now })
    }

    private func image(_ side: CGFloat = 900) -> UIImage { PinTestPhoto.image(seed: 1, size: CGSize(width: side, height: side)) }

    private func waratah() -> PlantLogDraft {
        PlantLogDraft(answer: .species, name: "Telopea truncata", common: "tasmanian waratah", p: 0.96,
                      candidates: [LoggedCandidate(name: "Telopea truncata", common: "tasmanian waratah", p: 0.96, key: "Telopea truncata"),
                                   LoggedCandidate(name: "Orites revolutus", p: 0.02)], modelID: "test")
    }

    @discardableResult
    private func log(_ draft: PlantLogDraft, in s: PinStore) async throws -> LoggedPlant {
        let id = try await s.logPlant(draft, photo: .file(PinTestPhoto.jpeg(seed: 3)), thumbnail: image())
        return try #require(s.plant(id))
    }

    @Test func keepsTheAnswerThePhotoAndThePlace() async throws {
        let clock = DateBox()
        let s = store(clock)
        var draft = waratah()
        draft.takenAt = clock.now.addingTimeInterval(-3600)
        draft.latitude = -42.671
        draft.longitude = 146.567
        draft.accuracy = 5
        draft.placement = .gps
        let p = try await log(draft, in: s)
        #expect(p.displayName == "Telopea truncata" && p.commonHeadline == "Tasmanian waratah" && p.p == 0.96)
        #expect(p.takenAt == draft.takenAt && p.dateKnown && p.placement == .gps && p.accuracy == 5)
        #expect(p.place == "Tarn Shelf" && !p.area.isEmpty)
        #expect(p.candidateList.map(\.name) == ["Telopea truncata", "Orites revolutus"])
        // a 400 px square for lists; the whole photo beside it
        let thumb = try #require(p.photo?.thumbnail.flatMap(UIImage.init(data:)))
        #expect(thumb.size == CGSize(width: 400, height: 400))
        #expect(p.photo?.width == 1600 && p.photo?.height == 1200)
        let photoID = try #require(p.photo?.id)
        #expect(await PinStore.plantPhoto(photoID, in: s.container, pixels: 800) != nil)
        // saved, not only held in memory; pins untouched
        #expect(try ModelContext(s.container).fetchCount(FetchDescriptor<LoggedPlant>()) == 1)
        #expect(s.pins.isEmpty)
    }

    @Test func aPhotoWithoutDateOrPlaceIsNotGuessed() async throws {
        let s = store()
        let p = try await log(waratah(), in: s)
        #expect(p.lat == nil && p.lon == nil && p.placement == .unknown && !p.dateKnown)
        #expect(PlantLogText.place(p) == nil && PlantLogText.time(p) == "")
        #expect(PlantLogText.whenAndHow(p).contains("no date"))
        #expect(s.mapPlants.isEmpty && s.plants.count == 1)
    }

    /// "Where you are now" ranks a library photo's suggestions but never
    /// becomes the place where it grew; a photo just taken has a fix.
    @Test func onlyAPhotoTakenHereGetsThisPlace() throws {
        let here = CLLocation(coordinate: .init(latitude: -42.9, longitude: 147.3), altitude: 0, horizontalAccuracy: 6,
                              verticalAccuracy: -1, timestamp: Date())
        let far = CLLocation(coordinate: .init(latitude: -42.9, longitude: 147.3), altitude: 0, horizontalAccuracy: 900,
                             verticalAccuracy: -1, timestamp: Date())
        let session = PlantIDSession()
        let result = PlantIDResult(answer: .notSure, candidates: [], genera: [], usedLocation: true)
        let library = try PlantIDPhoto.decode(PinTestPhoto.jpeg(seed: 1))
        #expect(session.logDraft(photo: library, result: result, plant: { _ in nil }).placement == .unknown)
        let taken = Date()
        let camera = try PlantIDPhoto.decode(camera: image(), date: taken, fix: here)
        let draft = session.logDraft(photo: camera, result: result, plant: { _ in nil })
        #expect(draft.placement == .gps && draft.latitude == -42.9 && draft.accuracy == 6 && draft.takenAt == taken)
        // a fix too coarse to say where a plant grew is no place
        let coarse = try PlantIDPhoto.decode(camera: image(), date: taken, fix: far)
        #expect(session.logDraft(photo: coarse, result: result, plant: { _ in nil }).latitude == nil)
        // shot an hour ago, accepted now: today's position isn't its place
        let earlier = try PlantIDPhoto.decode(camera: image(), date: taken.addingTimeInterval(-3600), fix: here)
        #expect(session.logDraft(photo: earlier, result: result, plant: { _ in nil }).placement == .unknown)
        let shutter = PlantIDPhoto.shutterDate(.init(values: ["{Exif}": ["DateTimeOriginal": "2026:12:19 14:12:00", "OffsetTimeOriginal": "+11:00"]]))
        #expect(shutter == ISO8601DateFormatter().date(from: "2026-12-19T03:12:00Z"))
    }

    @Test func framedAgainUpdatesTheSameEntry() async throws {
        let s = store()
        let p = try await log(waratah(), in: s)
        s.setPlantNote(p, "By the gate")
        s.setPlantVerdict(p, right: true)
        #expect(s.reanswer(p.id, PlantLogDraft(answer: .species, name: "Orites revolutus", p: 0.8), thumbnail: image()))
        // the name she confirmed stays hers; IzzyMap's new answer is noted
        #expect(s.plants.count == 1 && p.displayName == "Telopea truncata" && p.note == "By the gate")
        #expect(p.verdictKind == .other && p.name == "Orites revolutus")
        #expect(s.reanswer(p.id, PlantLogDraft(answer: .unsure), thumbnail: image()))
        #expect(p.displayName == "Telopea truncata")
        // unconfirmed, the new answer is its name; a place found late fills in
        let q = try await log(PlantLogDraft(answer: .species, name: "Telopea truncata"), in: s)
        let picture = q.photo?.id
        var late = PlantLogDraft(answer: .species, name: "Orites revolutus", p: 0.8)
        late.latitude = -42.9
        late.longitude = 147.2
        late.placement = .gps
        #expect(q.placement == .unknown && s.reanswer(q.id, late, thumbnail: image()))
        #expect(q.displayName == "Orites revolutus" && q.verdictKind == .open && q.photo?.id != picture)
        #expect(q.lat == -42.9 && q.placement == .gps)
        // a known place stays
        late.latitude = -41
        #expect(s.reanswer(q.id, late, thumbnail: image()) && q.lat == -42.9)
        let session = PlantIDSession()
        session.logState = .saved(p.id)
        #expect(session.logState(in: s) == .saved(p.id))
        s.deletePlant(p)
        #expect(session.logState(in: s) == .none)
        #expect(!s.reanswer(p.id, waratah(), thumbnail: image()))
    }

    @Test func herNameWinsAndIzzyMapsStays() async throws {
        let s = store()
        let p = try await log(waratah(), in: s)
        #expect(PlantVerdictText.namedBy(p).hasPrefix("IzzyMap, "))
        s.setPlantVerdict(p, right: true)
        #expect(p.verdictKind == .right && p.displayName == "Telopea truncata")
        s.namePlant(p, "  Telopea   speciosissima ", common: nil)
        #expect(p.displayName == "Telopea speciosissima" && p.commonHeadline == nil)
        #expect(p.name == "Telopea truncata" && PlantVerdictText.namedBy(p).hasPrefix("You. IzzyMap said Telopea truncata"))
        // IzzyMap's own answer picked again means it was right
        s.namePlant(p, "telopea truncata", common: nil)
        #expect(p.verdictKind == .right && p.givenName.isEmpty)
        s.namePlant(p, "   ", common: nil)
        #expect(p.verdictKind == .right)
    }

    @Test func genusAndUnsureAnswers() async throws {
        let s = store()
        let genus = try await log(PlantLogDraft(answer: .genus, name: "Eucalyptus", p: 0.6), in: s)
        #expect(genus.speciesName == nil && genus.mapLabel == "Eucalyptus sp." && genus.displayName == "Eucalyptus, species unsure")
        let unsure = try await log(PlantLogDraft(answer: .unsure), in: s)
        #expect(unsure.displayName == "Not sure yet" && unsure.mapLabel == nil && PlantVerdictText.namedBy(unsure).hasPrefix("Nobody yet"))
        #expect(s.sightings(of: unsure).isEmpty)
    }

    @Test func tagsNotesAndSightings() async throws {
        let s = store()
        let a = try await log(waratah(), in: s), b = try await log(waratah(), in: s)
        s.setPlantTags(a, PlantTags.adding("wet feet, red flowers", to: []))
        s.setPlantTags(b, ["red flowers"])
        #expect(s.plantTags == ["red flowers", "wet feet"])
        #expect(s.sightings(of: a).count == 2)
        #expect(PlantLogText.sightings([Date(), Date()])?.hasPrefix("You’ve logged it twice") == true)
        #expect(PlantLogText.sightings([Date()]) == nil)
        s.setPlantNote(a, "On a wet bank")
        s.flush()
        let saved = try ModelContext(s.container).fetch(FetchDescriptor<LoggedPlant>())
        #expect(saved.contains { $0.note == "On a wet bank" && $0.tags == "wet feet\nred flowers" })
    }

    @Test func deletedPlantsWaitThirtyDays() async throws {
        let clock = DateBox()
        let s = store(clock)
        let p = try await log(waratah(), in: s)
        s.deletePlant(p)
        #expect(s.plants.isEmpty && s.deletedPlants.count == 1 && !s.hasDeleted)
        s.restorePlant(p)
        #expect(s.plants.count == 1 && s.deletedPlants.isEmpty)
        s.deletePlant(p)
        clock.advance(days: 29)
        s.purge()
        #expect(s.deletedPlants.count == 1)
        clock.advance(days: 2)
        s.purge()
        #expect(s.deletedPlants.isEmpty)
        // its photo and original went with it
        let context = ModelContext(s.container)
        #expect(try context.fetchCount(FetchDescriptor<LoggedPhoto>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<LoggedOriginal>()) == 0)
    }

    @Test func placingOnTheMap() async throws {
        let s = store()
        let p = try await log(waratah(), in: s)
        let m = AppModel(shared: AppData(location: DataLocation(origin: .assetPacks, archives: [:]), tables: MapTables(), pins: s))
        m.layers.plants = false
        m.openPlantLog(p.id)
        #expect(m.modal?.presentation == .plantLog && m.plantLogTarget == p.id)
        m.startPlacingPlant(p.id)
        #expect(m.modal == nil && m.movingPlant == p.id && m.escapeStep == .cancelPinMove)
        m.escape()
        #expect(m.movingPlant == nil && p.lat == nil)
        m.startPlacingPlant(p.id)
        m.placePlant(at: .init(latitude: -42.671, longitude: 146.567))
        #expect(p.lat == -42.671 && p.placement == .map && m.movingPlant == nil)
        // its card opens and its mark is drawn, whatever the Layers tile said
        #expect(m.selection?.plantID == p.id && m.layers.plants && m.selectedMark?.id == p.id)
        // a slip of the finger is undone, the unknown place included
        #expect(m.pinUndo.map(PinUndoBanner.headline) == "Place set")
        m.startPlacingPlant(p.id)
        m.placePlant(at: .init(latitude: -42.9, longitude: 147.3))
        #expect(m.pinUndo.map(PinUndoBanner.headline) == "Plant moved")
        m.undoPinDelete()
        #expect(p.lat == -42.671 && p.placement == .map && m.selection?.plantID == p.id && m.pinUndo == nil)
        // an overlay change keeps her card; hiding the marks closes it
        m.layers.overlay = .geology
        #expect(m.selection?.plantID == p.id)
        m.layers.plants = false
        #expect(m.selection == nil)
        // the name of the spot follows
        for _ in 0 ..< 200 where p.place.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(p.place == "Tarn Shelf")
    }

    @Test func mapFeaturesCarryTheMark() async throws {
        let s = store()
        s.seedPlants()
        #expect(s.plants.count == 7 && s.deletedPlants.count == 1 && s.mapPlants.count == 6)
        let id = try #require(s.mapPlants.first?.id)
        let features = PlantMarkPresenter.features(s.mapPlants, selected: id)
        #expect(features.count == 6 && features.filter { $0.attributes["sel"] as? Bool == true }.count == 1)
        #expect(PlantMarkPresenter.drawn(selected: true).size.width > PlantMarkPresenter.drawn(selected: false).size.width)
    }

    /// A pins-only store from before the log opens with its pins intact.
    @Test func aPinStoreFromBeforeTheLogOpens() throws {
        let dir = URL.temporaryDirectory.appending(path: "plantlog-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Pins.store")
        do {
            let schema = Schema([PinProject.self, SavedPin.self, PinPhoto.self, PinPhotoOriginal.self])
            let old = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            let context = ModelContext(old)
            context.insert(SavedPin(lat: -42.9, lon: 147.3, placedBy: .map, project: nil, now: Date()))
            try context.save()
        }
        let opened = PinStore.makeContainer(url: url)
        #expect(!opened.failed, "\(opened.error ?? "")")
        #expect(try ModelContext(opened.container).fetchCount(FetchDescriptor<SavedPin>()) == 1)
        #expect(try ModelContext(opened.container).fetchCount(FetchDescriptor<LoggedPlant>()) == 0)
    }

    @Test func layerStateKeepsTheMarksChoice() throws {
        var state = LayerState()
        state.plants = false
        #expect(try JSONDecoder().decode(LayerState.self, from: JSONEncoder().encode(state)).plants == false)
        // a state stored before the log: shown
        #expect(try JSONDecoder().decode(LayerState.self, from: Data(#"{"pins":false}"#.utf8)).plants)
    }
}
