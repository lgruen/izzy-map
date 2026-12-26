import CoreLocation
import Foundation
import IzzyKit
import SwiftData
import UIKit

/// A plant about to be logged: everything known at the moment she taps
/// Keep, as values (the photo is encoded and written off the main actor).
nonisolated struct PlantLogDraft: Sendable {
    var takenAt: Date?
    var latitude: Double?
    var longitude: Double?
    var accuracy: Double?
    var placement: LoggedPlant.Placement = .unknown
    var answer: LoggedPlant.Answer = .unsure
    var name = ""
    var common = ""
    var p = 0.0
    var candidates: [LoggedCandidate] = []
    var modelID = ""
    /// Search names for the spot (filled in just before it is written).
    var place = PlaceName()
}

/// The photo she identified as it came in, kept until she logs it (or not).
nonisolated enum PlantIDSourcePhoto: Sendable {
    /// The library file's bytes, or a test's.
    case file(Data)
    /// The camera's image and metadata, when it was taken, and the fix the
    /// map had at that moment.
    case camera(UIImage, metadata: PinStore.CameraMetadata?, date: Date, fix: CLLocation?)
    /// The same, encoded (`PlantIDSession.encodeCapture`).
    case captured(PinPhotoImport, date: Date, fix: CLLocation?)
}

/// The plant log in the pins' store (`PinStore`): the same container, the
/// same save-and-signal, the same 30 days in Recently deleted.
extension PinStore {
    func plant(_ id: UUID) -> LoggedPlant? { plants.first { $0.id == id } }

    /// The plants the map draws: those whose place is known.
    var mapPlants: [LoggedPlant] { plants.filter { $0.lat != nil && $0.lon != nil } }

    /// Every tag in use, most used first.
    var plantTags: [String] { PlantTags.inUse(plants.map(\.tagList)).map(\.tag) }

    /// The other times she logged this species, oldest first (itself
    /// included); empty while it has no species.
    func sightings(of plant: LoggedPlant) -> [LoggedPlant] {
        guard let species = plant.speciesName else { return [] }
        return plants.filter { $0.speciesName == species }.sorted { $0.takenAt < $1.takenAt }
    }

    // MARK: Adding

    /// Encodes the photo, names the place and writes the record; its id.
    /// `thumbnail`: the framed square. Everything slow is off the main actor.
    func logPlant(_ draft: PlantLogDraft, photo: PlantIDSourcePhoto, thumbnail: UIImage) async throws -> UUID {
        // pending typing first: this save is another context's
        flush()
        var draft = draft
        if let lat = draft.latitude, let lon = draft.longitude { draft.place = await Self.placeName(latitude: lat, longitude: lon) }
        let ready = draft, container = container, started = now()
        let id = try await Task.detached(priority: .userInitiated) {
            let imported: PinPhotoImport = switch photo {
            case let .file(data):
                try PinPhotoPipeline.library(data)
            case let .camera(image, metadata, date, fix):
                try PinPhotoPipeline.camera(image, metadata: metadata?.values, position: fix.map(PinPhotoPipeline.Position.init), date: date)
            case let .captured(ready, _, _):
                ready
            }
            guard let square = Self.squareJPEG(thumbnail) else { throw PinPhotoPipeline.ImportError.encodeFailed }
            return try Self.insertPlant(ready, photo: imported, thumbnail: square, in: container, now: started)
        }.value
        reload()
        return id
    }

    /// Written and saved in a context of its own, so the original's bytes
    /// never sit in the main one (as `insert` does for pin photos).
    nonisolated static func insertPlant(_ draft: PlantLogDraft, photo imported: PinPhotoImport, thumbnail: Data,
                                        in container: ModelContainer, now: Date) throws -> UUID {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let plant = LoggedPlant(now: now)
        let taken = draft.takenAt ?? imported.capturedAt
        plant.takenAt = taken ?? now
        plant.dateKnown = taken != nil
        plant.lat = draft.latitude
        plant.lon = draft.longitude
        plant.accuracy = draft.accuracy
        plant.placedBy = draft.placement.rawValue
        plant.place = draft.place.name
        plant.area = draft.place.area
        plant.answer = draft.answer.rawValue
        plant.name = draft.name
        plant.common = draft.common
        plant.p = draft.p
        plant.candidates = LoggedCandidate.encode(draft.candidates)
        plant.modelID = draft.modelID
        let photo = LoggedPhoto(thumbnail: thumbnail, width: imported.width, height: imported.height, bytes: imported.bytes)
        let original = LoggedOriginal(data: imported.original)
        context.insert(plant)
        context.insert(photo)
        context.insert(original)
        photo.original = original
        plant.photo = photo
        try context.save()
        return plant.id
    }

    /// The framed square as a list shows it: JPEG, at most 400 px.
    nonisolated static func squareJPEG(_ image: UIImage, side: CGFloat = 400) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let pixels = min(side, min(image.size.width, image.size.height) * image.scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let k = pixels / min(image.size.width, image.size.height)
        let drawn = CGSize(width: image.size.width * k, height: image.size.height * k)
        return UIGraphicsImageRenderer(size: CGSize(width: pixels, height: pixels), format: format)
            .jpegData(withCompressionQuality: 0.75) { _ in
                image.draw(in: CGRect(x: (pixels - drawn.width) / 2, y: (pixels - drawn.height) / 2, width: drawn.width, height: drawn.height))
            }
    }

    /// What the spot is called (the bundled place names); empty when the
    /// index can't be read — a log entry never fails for want of a name.
    static func placeName(latitude: Double, longitude: Double) async -> PlaceName {
        guard let index = try? await SearchIndexStore.shared.get() else { return PlaceName() }
        return await Task.detached(priority: .userInitiated) { index.placeName(longitude: longitude, latitude: latitude) }.value
    }

    /// The same photo framed and identified again: its entry takes the new
    /// answer and square; her note, tags, place and the name she gave or
    /// confirmed stay.
    func reanswer(_ id: UUID, _ draft: PlantLogDraft, thumbnail: UIImage) -> Bool {
        guard let plant = plant(id), let square = Self.squareJPEG(thumbnail) else { return false }
        let same = plant.answer == draft.answer.rawValue && PlantTags.same(plant.name, draft.name)
        if plant.verdictKind == .right, !same {
            if let species = plant.speciesName {
                // "right" was said of the old answer: that stays its name
                plant.verdict = LoggedPlant.Verdict.other.rawValue
                plant.givenName = species
                plant.givenCommon = plant.common
            } else {
                plant.verdict = LoggedPlant.Verdict.open.rawValue
            }
        }
        plant.answer = draft.answer.rawValue
        plant.name = draft.name
        plant.common = draft.common
        plant.p = draft.p
        plant.candidates = LoggedCandidate.encode(draft.candidates)
        plant.modelID = draft.modelID
        if let photo = plant.photo {
            photo.thumbnail = square
            // thumbnails are cached by id, on her other devices too: a new
            // picture is a new id
            photo.id = UUID()
        }
        // kept before the fix from the shutter's moment had arrived
        let placed = plant.placement == .unknown && plant.lat == nil ? draft.latitude.flatMap { lat in draft.longitude.map { (lat, $0) } } : nil
        if let (lat, lon) = placed {
            plant.lat = lat
            plant.lon = lon
            plant.accuracy = draft.accuracy
            plant.placedBy = draft.placement.rawValue
        }
        plantTouched(plant)
        if let (lat, lon) = placed { nameThePlace(id, latitude: lat, longitude: lon) }
        return true
    }

    // MARK: Editing

    func setPlantNote(_ plant: LoggedPlant, _ note: String) {
        guard plant.note != note else { return }
        plant.note = note
        plantTouched(plant, saveNow: false)
    }

    func setPlantTags(_ plant: LoggedPlant, _ tags: [String]) {
        let stored = PlantTags.stored(tags)
        guard plant.tags != stored else { return }
        plant.tags = stored
        plantTouched(plant)
    }

    /// "Yes, that's it"; or back to not having said.
    func setPlantVerdict(_ plant: LoggedPlant, right: Bool) {
        plant.verdict = (right ? LoggedPlant.Verdict.right : .open).rawValue
        plant.givenName = ""
        plant.givenCommon = ""
        plantTouched(plant)
    }

    /// Her name for it. IzzyMap's own answer picked again is "right".
    func namePlant(_ plant: LoggedPlant, _ name: String, common: String?) {
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty else { return }
        if plant.answerKind == .species, PlantTags.same(plant.name, name) {
            setPlantVerdict(plant, right: true)
            return
        }
        plant.verdict = LoggedPlant.Verdict.other.rawValue
        plant.givenName = name
        plant.givenCommon = common ?? ""
        plantTouched(plant)
    }

    /// Set or moved by hand on the map; its name follows from the place names.
    func placePlant(_ id: UUID, latitude: Double, longitude: Double) {
        guard let plant = plant(id) else { return }
        plant.lat = latitude
        plant.lon = longitude
        plant.accuracy = nil
        plant.placedBy = LoggedPlant.Placement.map.rawValue
        plant.place = ""
        plant.area = ""
        plantTouched(plant)
        nameThePlace(id, latitude: latitude, longitude: longitude)
    }

    private func nameThePlace(_ id: UUID, latitude: Double, longitude: Double) {
        Task {
            let name = await Self.placeName(latitude: latitude, longitude: longitude)
            // moved again, or deleted, meanwhile: that one's own lookup answers
            guard let plant = self.plant(id), plant.lat == latitude, plant.lon == longitude, name != plant.placeName else { return }
            plant.place = name.name
            plant.area = name.area
            plantTouched(plant)
        }
    }

    /// Undo of `placePlant`.
    func putBack(_ spot: AppModel.PlantSpot) {
        guard let plant = plant(spot.plant) else { return }
        plant.lat = spot.latitude
        plant.lon = spot.longitude
        plant.accuracy = spot.accuracy
        plant.placedBy = spot.placedBy
        plant.place = spot.place
        plant.area = spot.area
        plantTouched(plant)
    }

    // MARK: Deleting

    func deletePlant(_ plant: LoggedPlant) {
        plant.deletedAt = now()
        plantTouched(plant)
    }

    func restorePlant(_ plant: LoggedPlant) {
        plant.deletedAt = nil
        plantTouched(plant)
    }

    /// "Delete now" for the plants with these ids (ids: the dialog never
    /// holds a record).
    func deletePlantsNow(_ ids: Set<UUID>) {
        for plant in deletedPlants where ids.contains(plant.id) { container.mainContext.delete(plant) }
        commit()
    }

    // MARK: The photo

    /// The whole photo, downsampled, read and decoded off the main actor.
    @concurrent
    nonisolated static func plantPhoto(_ photoID: UUID, in container: ModelContainer, pixels: Int) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<LoggedPhoto>(predicate: #Predicate { $0.id == photoID })
        guard let data = (try? context.fetch(descriptor))?.first?.original?.data, !Task.isCancelled else { return nil }
        return PinPhotoPipeline.image(data, pixels: pixels)
    }

    /// The square, from memory after the first look.
    func plantThumbnail(_ plant: LoggedPlant) -> UIImage? {
        guard let photo = plant.photo else { return nil }
        return PinThumbnails.image(id: photo.id) { photo.thumbnail }
    }

    private func plantTouched(_ plant: LoggedPlant, saveNow: Bool = true) {
        plant.modifiedAt = now()
        if saveNow { commit() } else { scheduleSave() }
    }

    #if DEBUG
    /// `-debugSeedPlants YES` (screenshots, UI tests; with `-pinsInMemory`):
    /// seven plants with drawn photos over three walks — one without a
    /// place, one genus-only, one she renamed — and one in Recently deleted.
    func seedPlants() {
        let day: TimeInterval = 86_400
        typealias Seed = (name: String, common: String, p: Double, lat: Double?, lon: Double?, ago: TimeInterval, tags: String)
        let seeds: [Seed] = [
            ("Nothofagus gunnii", "deciduous beech", 0.94, -42.6700, 146.5662, 1 * day, "alpine"),
            ("Richea scoparia", "scoparia", 0.97, -42.6712, 146.5700, 1 * day + 5400, "alpine\nfor clients"),
            ("Eucalyptus coccifera", "snow peppermint", 0.71, -42.6838, 146.5915, 1 * day + 9000, "alpine"),
            ("Telopea truncata", "tasmanian waratah", 0.96, -42.9150, 147.2460, 14 * day, "red flowers"),
            ("Bauera rubioides", "wiry bauera", 0.88, -42.9162, 147.2440, 14 * day + 2000, "wet feet"),
            ("Eucalyptus", "", 0.63, -42.9200, 147.2480, 14 * day + 4000, ""),
            ("Blandfordia punicea", "christmas bells", 0.91, nil, nil, 22 * day, "red flowers\nwet feet"),
            ("Orites revolutus", "revolute orites", 0.55, -42.9100, 147.2300, 23 * day, ""),
        ]
        for (i, s) in seeds.enumerated() {
            guard let imported = try? PinPhotoPipeline.library(PinTestPhoto.jpeg(seed: i)),
                  let image = UIImage(data: imported.thumbnail), let square = Self.squareJPEG(image) else { continue }
            var draft = PlantLogDraft(takenAt: now().addingTimeInterval(-s.ago), latitude: s.lat, longitude: s.lon,
                                      accuracy: s.lat == nil ? nil : 5, placement: s.lat == nil ? .unknown : .gps)
            draft.answer = s.common.isEmpty ? .genus : .species
            draft.name = s.name
            draft.common = s.common
            draft.p = s.p
            draft.candidates = [LoggedCandidate(name: s.common.isEmpty ? "Eucalyptus delegatensis" : s.name, common: s.common, p: s.p, key: s.name),
                                LoggedCandidate(name: "Orites revolutus", common: "revolute orites", p: 0.02, key: "Orites revolutus")]
            if let lat = s.lat { draft.place = lat > -42.8 ? PlaceName(name: "Tarn Shelf", area: "Mount Field") : PlaceName(name: "The Springs", area: "Wellington Park") }
            guard let id = try? Self.insertPlant(draft, photo: imported, thumbnail: square, in: container, now: now()) else { continue }
            reload()
            guard let plant = plant(id) else { continue }
            plant.tags = s.tags
            if i == 4 { namePlant(plant, "Bauera sessiliflora", common: nil) }
            if i == seeds.count - 1 { deletePlant(plant) }
        }
        commit()
    }
    #endif
}
