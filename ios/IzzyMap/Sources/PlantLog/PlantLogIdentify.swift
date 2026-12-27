import CoreLocation
import IzzyKit
import SwiftUI

/// Where the answer on screen stands with the plant log. Nothing is kept
/// until she asks (Izzy, 2026-12-26).
nonisolated enum PlantLogState: Equatable, Sendable {
    case none, saving, saved(UUID)
    case failed(String)

    var failed: Bool { if case .failed = self { true } else { false } }
}

extension PlantIDSession {
    /// Keeps the answer on screen. The write belongs to the store: it
    /// finishes even when Identify closes right after the tap.
    func keepInLog(_ store: PinStore, plant: @escaping (Int) -> Plant?) {
        guard let photo, let source = photo.source, let result, let square = cropImage, !store.openFailed,
              logState(in: store) == .none || logState.failed else { return }
        let draft = logDraft(photo: photo, result: result, plant: plant)
        logState = .saving
        let serial = resultCount, display = photo.display, before = keepTask
        let task = Task { () -> PlantLogState in
            // this photo has an entry (or is getting one): it follows
            if let before, case let .saved(id) = await before.value, store.plant(id) != nil {
                return store.reanswer(id, draft, thumbnail: square) ? .saved(id) : .failed("Try again.")
            }
            do { return .saved(try await store.logPlant(draft, photo: source, thumbnail: square)) } catch {
                return .failed(error.localizedDescription)
            }
        }
        keepTask = task
        Task {
            let outcome = await task.value
            if case let .saved(id) = outcome, self.photo?.display === display { loggedID = id }
            // another photo or another answer meanwhile: its own state stands
            if resultCount == serial, logState == .saving { logState = outcome }
        }
    }

    /// The state to show: an entry deleted since is not "in your log".
    func logState(in store: PinStore) -> PlantLogState {
        if case let .saved(id) = logState, store.plant(id) == nil { return .none }
        return logState
    }

    /// The answer as a log entry. The place is where the PHOTO was taken:
    /// the file's own position, or — only for a photo just taken here — the
    /// device's. A library photo without a position has none, although
    /// "where you are now" helped to rank its suggestions.
    func logDraft(photo: PlantIDPhoto, result: PlantIDResult, plant: (Int) -> Plant?) -> PlantLogDraft {
        var d = PlantLogDraft()
        switch photo.source {
        case .file?, nil:
            if let at = photo.location {
                d.latitude = at.latitude
                d.longitude = at.longitude
                d.placement = .photo
            }
        case let .camera(_, _, date, fix)?, let .captured(_, date, fix)?:
            d.takenAt = date
            if let fix = [fix, locatedFix].compactMap({ $0 }).first(where: { Self.names($0, at: date) }) {
                d.latitude = fix.coordinate.latitude
                d.longitude = fix.coordinate.longitude
                d.accuracy = fix.horizontalAccuracy
                d.placement = .gps
            }
        }
        func common(_ i: Int) -> String? { plant(i)?.common ?? label(i)?.common }
        switch result.answer {
        case let .species(i, p):
            d.answer = .species
            d.name = label(i)?.name ?? ""
            d.common = common(i) ?? ""
            d.p = p
        case let .genus(genus, p):
            d.answer = .genus
            d.name = genus
            d.p = p
        case .notSure:
            d.answer = .unsure
            d.p = result.candidates.first?.p ?? 0
        }
        d.candidates = result.candidates.compactMap { c in
            guard let l = label(c.label) else { return nil }
            let guide = plant(c.label)
            return LoggedCandidate(name: l.name, common: common(c.label), family: l.family, p: c.p, key: guide.map { $0.species ?? $0.name })
        }
        d.modelID = modelID ?? ""
        return d
    }

    /// Accurate enough to say where a plant grew (a pin's own rule), and
    /// from when the shutter went: not from where she looked at it later.
    nonisolated static func names(_ fix: CLLocation, at date: Date) -> Bool {
        fix.horizontalAccuracy >= 0 && fix.horizontalAccuracy <= AppModel.pinMaxAccuracy
            && abs(fix.timestamp.timeIntervalSince(date)) <= 120
    }
}

/// Under the answer: "Keep in my plant log", then that it is there.
struct KeepInLogRow: View {
    let state: PlantLogState
    /// The photo is in the log already; this answer would replace the old.
    var updates = false
    /// The store couldn't be opened: nothing kept now would last.
    var unavailable = false
    let keep: () -> Void
    let open: (UUID) -> Void

    var body: some View {
        Group {
            if unavailable {
                Label("You can’t save this plant right now because your plant log couldn’t be opened. Close IzzyMap, open it again, and try once more.",
                      systemImage: StateSymbol.failed)
                    .font(.footnote)
                    .foregroundStyle(DesignColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            } else { switch state {
            case .none, .saving:
                button
            case let .saved(id):
                HStack(spacing: 8) {
                    Label("In your plant log", systemImage: "checkmark")
                        .font(.body)
                        .foregroundStyle(DesignColor.ink)
                        .accessibilityIdentifier("plant-log-kept")
                    Spacer(minLength: 8)
                    GetButton(title: "Open") { open(id) }
                        .accessibilityIdentifier("plant-log-open")
                }
                .frame(minHeight: 50)
            case let .failed(why):
                VStack(alignment: .leading, spacing: 6) {
                    Label("This plant couldn’t be saved. \(why)", systemImage: StateSymbol.failed)
                        .font(.footnote)
                        .foregroundStyle(DesignColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    button
                }
            } }
        }
        // a small tap of confirmation: it is safe now
        .sensoryFeedback(.success, trigger: state) { _, new in if case .saved = new { true } else { false } }
    }

    private var button: some View {
        Button(action: keep) {
            HStack(spacing: 8) {
                if state == .saving { ProgressView().tint(Color(uiColor: .systemBackground)) }
                Text(state == .saving ? "Keeping…" : updates ? "Update my plant log" : "Keep in my plant log")
            }
            .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(DesignColor.ink)
        .foregroundStyle(Color(uiColor: .systemBackground))
        .controlSize(.large)
        .disabled(state == .saving)
        .accessibilityIdentifier("plant-log-keep")
    }
}

/// Identify's first screen, under the buttons: the latest plants and the
/// way to the whole log. Nothing until there is one.
struct RecentPlants: View {
    let store: PinStore
    let open: (UUID) -> Void
    let seeAll: () -> Void

    var body: some View {
        if !store.plants.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Plant log")
                        .font(.headline)
                        .foregroundStyle(DesignColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("See all", action: seeAll)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DesignColor.ink)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("plant-log-all")
                }
                ForEach(Array(store.plants.prefix(2)), id: \.id) { plant in
                    Button { open(plant.id) } label: { PlantLogRow(store: store, plant: plant, showsDate: true) }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                    Divider()
                }
            }
            .frame(maxWidth: 420)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("plant-log-recent")
        }
    }
}
