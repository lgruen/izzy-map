import Foundation
import IzzyKit
import SwiftData

// The plant log's records (docs/PLANT_LOG.md), in the pins' store and so
// synced the same way (Pins/PinModels.swift has CloudKit's rules: every
// property optional or defaulted, relationships optional with one inverse,
// names permanent once deployed). Entities of their own: the deployed pin
// records are not touched, and while `Features.plantLog` is off the store
// doesn't even know these.

/// A plant she identified and kept: the answer as it was given, where and
/// when it grew, and what she says about it.
@Model
nonisolated final class LoggedPlant {
    var id: UUID = UUID()
    /// When it was put in the log.
    var createdAt: Date = Date.distantPast
    var modifiedAt: Date = Date.distantPast
    /// Soft delete: restorable for 30 days, then purged.
    var deletedAt: Date?

    /// When the photo was taken; `createdAt` when the file didn't say
    /// (`dateKnown` false).
    var takenAt: Date = Date.distantPast
    var dateKnown: Bool = true

    /// WGS84 degrees; nil: place unknown (never guessed).
    var lat: Double?
    var lon: Double?
    /// Metres, for a GPS fix.
    var accuracy: Double?
    /// `Placement` raw value.
    var placedBy: String = Placement.unknown.rawValue
    /// The nearest landmark and the locality (IzzyKit `PlaceName`), "" when unknown.
    var place: String = ""
    var area: String = ""

    /// `Answer` raw value.
    var answer: String = Answer.unsure.rawValue
    /// The species IzzyMap named, or the genus; "" when unsure.
    var name: String = ""
    var common: String = ""
    /// The share it gave its answer (0…1).
    var p: Double = 0
    /// The closest matches (`LoggedCandidate` JSON), best first.
    var candidates: String = "[]"
    /// Which model answered (pipeline.json `model.id`).
    var modelID: String = ""

    /// Her word: `Verdict` raw value, and the name she gave it instead.
    var verdict: String = Verdict.open.rawValue
    var givenName: String = ""
    var givenCommon: String = ""
    var note: String = ""
    /// `PlantTags.stored`.
    var tags: String = ""

    @Relationship(deleteRule: .cascade, inverse: \LoggedPhoto.plant)
    var photo: LoggedPhoto?

    init(now: Date) {
        id = UUID()
        createdAt = now
        modifiedAt = now
        takenAt = now
    }

    nonisolated enum Placement: String, Sendable {
        /// The device's position when she took the photo in Identify.
        case gps
        /// The photo file's own position.
        case photo
        /// Set by hand on the map.
        case map
        /// Not known.
        case unknown
    }

    nonisolated enum Answer: String, Sendable { case species, genus, unsure }

    nonisolated enum Verdict: String, Sendable {
        /// She hasn't said.
        case open
        case right
        /// `givenName` is what it is.
        case other
    }

    var placement: Placement { Placement(rawValue: placedBy) ?? .unknown }
    var answerKind: Answer { Answer(rawValue: answer) ?? .unsure }
    var verdictKind: Verdict { Verdict(rawValue: verdict) ?? .open }
    /// Its place is on the app's map.
    var isInTasmania: Bool {
        guard let lat, let lon else { return false }
        return PlantIDModel.inTasmania(GeoPoint(longitude: lon, latitude: lat))
    }
    var tagList: [String] { PlantTags.parse(tags) }
    var candidateList: [LoggedCandidate] { LoggedCandidate.decode(candidates) }
    var placeName: PlaceName { PlaceName(name: place, area: area) }
}

/// A logged plant's photo as lists show it: a square JPEG of the part she
/// framed. The full image is a record of its own (as for pins), read only
/// when the photo is opened.
@Model
nonisolated final class LoggedPhoto {
    var id: UUID = UUID()
    var plant: LoggedPlant?
    /// The framed square, about 400 px.
    var thumbnail: Data?
    /// The original's upright pixel size and bytes.
    var width: Int = 0
    var height: Int = 0
    var bytes: Int = 0
    @Relationship(deleteRule: .cascade, inverse: \LoggedOriginal.photo)
    var original: LoggedOriginal?

    init(thumbnail: Data, width: Int, height: Int, bytes: Int) {
        id = UUID()
        self.thumbnail = thumbnail
        self.width = width
        self.height = height
        self.bytes = bytes
    }
}

/// The whole photo: HEIC from the camera, the library file's own bytes
/// (`PinPhotoPipeline`).
@Model
nonisolated final class LoggedOriginal {
    var photo: LoggedPhoto?
    @Attribute(.externalStorage) var data: Data?

    init(data: Data) { self.data = data }
}

// MARK: - Names

/// What a logged plant is called (one rule for the diary, the page, the map
/// and Recently deleted): her name for it, else IzzyMap's species, else
/// what IzzyMap could say.
extension LoggedPlant {
    /// The species it stands for; nil while nobody has named one.
    nonisolated var speciesName: String? {
        if verdictKind == .other, !givenName.isEmpty { return givenName }
        return answerKind == .species && !name.isEmpty ? name : nil
    }

    /// The common name as a headline ("Tasmanian waratah").
    nonisolated var commonHeadline: String? {
        guard speciesName != nil else { return nil }
        return CommonName.headline(verdictKind == .other ? givenCommon : common)
    }

    /// The name in plain letters (search, dialogs, UI tests).
    nonisolated var displayName: String {
        speciesName ?? (answerKind == .genus && !name.isEmpty ? "\(name), species unsure" : "Not sure yet")
    }

    /// Typeset: taxa in italics.
    nonisolated var typesetName: AttributedString {
        if let speciesName { return BotanicalNames.species(speciesName) }
        guard answerKind == .genus, !name.isEmpty else { return AttributedString("Not sure yet") }
        return BotanicalNames.species(name) + AttributedString(", species unsure")
    }

    /// Its map label: the species, or the genus with "sp."; none while unsure.
    nonisolated var mapLabel: String? {
        MapText.latin1Label(speciesName ?? (answerKind == .genus && !name.isEmpty ? "\(name) sp." : ""))
    }

    /// What the log's search looks through.
    nonisolated var searchFields: [String] {
        [displayName, commonHeadline ?? "", place, area, note] + tagList
    }
}
