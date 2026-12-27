import IzzyKit
import SwiftUI

/// A guide plant's sheet opened from the log: its records and mini-map
/// centre on where SHE found it.
nonisolated struct PlantLogSheet: Hashable, Sendable {
    let id: Int
    let key: String
    var latitude: Double?
    var longitude: Double?
}

nonisolated enum PlantLogRoute: Hashable, Sendable {
    case plant(UUID)
    case sheet(PlantLogSheet)
    case deleted
}

/// The plant log on its own (`Presentation.plantLog`: Layers ▸ Plant log, a
/// plant's card on the map). Identify pushes the same pages in its own
/// stack.
struct PlantLogScreen: View {
    let model: AppModel
    let store: PinStore
    @State private var path: [PlantLogRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            PlantLogList(store: store, open: { path.append(.plant($0)) }, openDeleted: { path.append(.deleted) })
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { model.dismissModal() }
                            .accessibilityIdentifier("plant-log-done")
                    }
                }
                .navigationDestination(for: PlantLogRoute.self) { route in
                    switch route {
                    case let .plant(id):
                        PlantLogPage(model: model, store: store, plantID: id, openPlant: { path.append(.sheet($0)) },
                                     gone: { if path.last == .plant(id) { path.removeLast() } })
                    case let .sheet(s):
                        PlantLogGuideSheet(model: model, sheet: s)
                    case .deleted:
                        PlantLogDeleted(store: store)
                    }
                }
        }
        .modalEscape(model, depth: path.count + (model.plantNaming ? 1 : 0)) {
            if model.plantNaming { model.plantNaming = false } else if !path.isEmpty { path.removeLast() }
        }
        .onAppear {
            guard let id = model.plantLogTarget else { return }
            model.plantLogTarget = nil
            if store.plant(id) != nil { path = [.plant(id)] }
        }
        .accessibilityIdentifier("plant-log-screen")
    }
}

/// The guide's plant sheet, as pushed from a logged plant.
struct PlantLogGuideSheet: View {
    let model: AppModel
    let sheet: PlantLogSheet

    var body: some View {
        PlantSheet(model: model, plantID: sheet.id, key: sheet.key,
                   context: PlantContext(code: nil, latitude: sheet.latitude, longitude: sheet.longitude),
                   source: "plant-log-\(sheet.id)", onClose: { model.dismissModal() })
            .navigationTitle("")
    }
}

// MARK: - The diary

/// The log as a diary (Izzy, 2026-12-26): a section per day, newest first,
/// with where the day was. Search looks through names, places, notes and
/// tags; a tag chip narrows to the plants carrying it.
struct PlantLogList: View {
    let store: PinStore
    let open: (UUID) -> Void
    let openDeleted: () -> Void
    @State private var query = ""
    @State private var tag: String?

    var body: some View {
        let tags = store.plantTags
        // a tag that went with its last plant narrows nothing
        let chosen = tag.flatMap { t in tags.first { PlantTags.same($0, t) } }
        let shown = store.plants.filter { plant in
            (chosen.map { c in plant.tagList.contains { PlantTags.same($0, c) } } ?? true)
                && PlantDiary.matches(query, fields: plant.searchFields)
        }
        PinsList {
            if store.plants.isEmpty {
                Section { PlantLogEmpty().listRowSeparator(.hidden) }.panelRows()
            } else {
                if !tags.isEmpty {
                    Section {
                        TagFilter(tags: tags, chosen: chosen) { tag = $0 }
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets())
                    }
                    .panelRows()
                }
                if shown.isEmpty {
                    Section {
                        Text(query.isEmpty ? "No plants with this tag." : "No logged plant matches “\(query)”.")
                            .font(.subheadline)
                            .foregroundStyle(DesignColor.secondaryInk)
                    }
                    .panelRows()
                }
                ForEach(PlantDiary.days(shown, date: \.takenAt, area: \.area), id: \.date) { day in
                    Section {
                        ForEach(day.items, id: \.id) { plant in
                            Button { open(plant.id) } label: { PlantLogRow(store: store, plant: plant) }
                                .buttonStyle(.plain)
                                .hoverEffect(.highlight)
                                .accessibilityIdentifier("plant-log-row-\(plant.displayName)")
                        }
                    } header: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(PlantLogText.day(day.date)).panelHeader()
                            Spacer(minLength: 12)
                            if let area = day.area {
                                Text(area)
                                    .font(.subheadline)
                                    .foregroundStyle(DesignColor.secondaryInk)
                                    .textCase(nil)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .panelRows()
                }
            }
            if !store.deletedPlants.isEmpty {
                Section {
                    Button(action: openDeleted) {
                        HStack(spacing: 12) {
                            GlyphSwatch(symbol: "trash")
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Recently deleted").foregroundStyle(DesignColor.ink)
                                Text("\(PlantLogText.count(store.deletedPlants.count)) · kept 30 days")
                                    .font(.subheadline)
                                    .foregroundStyle(DesignColor.secondaryInk)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityIdentifier("plant-log-deleted")
                }
                .panelRows()
            }
            if !store.plants.isEmpty || store.sync != nil {
                Section {} footer: { PinSyncLine(sync: store.sync, what: "plants") }
            }
        }
        .searchable(text: $query, prompt: "Name, place, note or tag")
        .navigationTitle("Plant log")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("plant-log")
    }
}

/// The tags as one scrolling line of chips; the chosen one is ink.
private struct TagFilter: View {
    let tags: [String]
    let chosen: String?
    let choose: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    let on = tag == chosen
                    Button { choose(on ? nil : tag) } label: { TagChip(tag: tag, on: on) }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityIdentifier("plant-log-filter-\(tag)")
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
    }
}

/// One tag: chrome, so a capsule in ink tones.
struct TagChip: View {
    let tag: String
    var on = false
    var removes = false

    var body: some View {
        HStack(spacing: 6) {
            Text(tag).lineLimit(1)
            if removes { Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(DesignColor.secondaryInk) }
        }
        .font(.subheadline)
        .foregroundStyle(on ? Color(uiColor: .systemBackground) : DesignColor.ink)
        .padding(.horizontal, 12)
        .frame(minHeight: 32)
        .background(on ? DesignColor.ink : DesignColor.ink.opacity(0.08), in: .capsule)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// A plant in the diary: the part she framed, the names, where; the time
/// trailing (the day is the section's), or the date where there is no day.
struct PlantLogRow: View {
    let store: PinStore
    let plant: LoggedPlant
    var showsDate = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            PlantLogThumb(store: store, plant: plant, side: 60)
            VStack(alignment: .leading, spacing: 2) {
                Text(plant.typesetName)
                    .fontDesign(.serif)
                    .foregroundStyle(DesignColor.ink)
                    .lineLimit(2)
                if let common = plant.speciesName == nil ? nil : (plant.verdictKind == .other ? plant.givenCommon : plant.common), !common.isEmpty {
                    Text(common)
                        .font(.subheadline)
                        .foregroundStyle(DesignColor.secondaryInk)
                }
                Text(PlantLogText.place(plant) ?? "Place unknown")
                    .font(.footnote)
                    .foregroundStyle(DesignColor.secondaryInk)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(showsDate ? PinText.shortDate(plant.takenAt) : PlantLogText.time(plant))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(DesignColor.secondaryInk)
                .fixedSize()
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The framed square (data is square: no radius).
struct PlantLogThumb: View {
    let store: PinStore
    let plant: LoggedPlant
    let side: CGFloat

    var body: some View {
        Group {
            if let image = store.plantThumbnail(plant) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color(uiColor: .tertiarySystemFill)
                    .overlay { Image(systemName: "leaf").foregroundStyle(DesignColor.secondaryInk) }
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .overlay { Rectangle().strokeBorder(DesignColor.keyline, lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}

private struct PlantLogEmpty: View {
    var body: some View {
        VStack(spacing: 14) {
            LeafViewfinder(pointSize: 44).foregroundStyle(DesignColor.ink)
            VStack(spacing: 6) {
                Text("No plants yet")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(DesignColor.ink)
                Text("Identify a plant, then tap “Keep in my plant log” under the answer. You can also use older photos from your library. IzzyMap keeps their date and place.")
                    .font(.subheadline)
                    .foregroundStyle(DesignColor.secondaryInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 320)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plant-log-empty")
    }
}

// MARK: - Recently deleted

struct PlantLogDeleted: View {
    let store: PinStore
    /// The plants the open question is about, by id; empty: no question.
    @State private var asking: Set<UUID> = []

    var body: some View {
        let plants = store.deletedPlants
        PinsList {
            Section {
                if plants.isEmpty {
                    Text("Nothing deleted in the last 30 days.")
                        .font(.subheadline)
                        .foregroundStyle(DesignColor.secondaryInk)
                }
                ForEach(plants, id: \.id) { plant in
                    HStack(spacing: 10) {
                        PlantLogThumb(store: store, plant: plant, side: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plant.typesetName).fontDesign(.serif).foregroundStyle(DesignColor.ink).lineLimit(2)
                            let days = store.daysLeft(plant.deletedAt)
                            Text(days == 1 ? "1 day left" : "\(days) days left")
                                .font(.subheadline)
                                .foregroundStyle(DesignColor.secondaryInk)
                        }
                        Spacer(minLength: 4)
                        Button { asking = [plant.id] } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(DesignColor.secondaryInk)
                                .frame(width: 40, height: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .accessibilityLabel("Delete now")
                        GetButton(title: "Restore") { store.restorePlant(plant) }
                            .accessibilityIdentifier("plant-log-restore-\(plant.displayName)")
                    }
                }
            } footer: {
                if plants.count > 1 {
                    Button("Delete all now") { asking = Set(plants.map(\.id)) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DesignColor.ink)
                        .frame(minHeight: 44)
                }
            }
            .panelRows()
        }
        .confirmationDialog(asking.count == 1 ? "Delete this plant now?" : "Delete all \(asking.count) plants now?",
                            isPresented: Binding(get: { !asking.isEmpty }, set: { if !$0 { asking = [] } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { store.deletePlantsNow(asking) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its photo goes too. This can’t be undone.")
        }
        .navigationTitle("Recently deleted")
        .navigationBarTitleDisplayMode(.inline)
        // overdue ones go now, not only at launch
        .onAppear { store.purge() }
    }
}

// MARK: - Words

nonisolated enum PlantLogText {
    static func count(_ n: Int) -> String { "\(n.formatted()) \(n == 1 ? "plant" : "plants")" }

    /// "Sat 19 December", with the year when it isn't this one.
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.wide)
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    /// When it was photographed; "" when only the day it was logged is known.
    static func time(_ plant: LoggedPlant) -> String {
        plant.dateKnown ? plant.takenAt.formatted(date: .omitted, time: .shortened) : ""
    }

    /// "Tarn Shelf", else the locality; "On the map" for a spot without a
    /// name; nil when the place is unknown.
    static func place(_ plant: LoggedPlant) -> String? {
        guard plant.lat != nil else { return nil }
        return [plant.place, plant.area].first { !$0.isEmpty } ?? (plant.isInTasmania ? "On the map" : "Outside Tasmania")
    }

    /// "19 Dec 2026, 14:12 · GPS ± 5 m", how the date and the place are known.
    static func whenAndHow(_ plant: LoggedPlant) -> String {
        [when(plant), how(plant)].compactMap { $0 }.joined(separator: " · ")
    }

    static func when(_ plant: LoggedPlant) -> String {
        plant.dateKnown ? PinText.dateTime(plant.takenAt) : "Logged \(PinText.dateTime(plant.createdAt)); the photo has no date"
    }

    static func how(_ plant: LoggedPlant) -> String? {
        switch plant.placement {
        case .gps: plant.accuracy.map { "GPS ± \(Int($0.rounded()))\u{00A0}m" } ?? "GPS"
        case .photo: "place from the photo"
        case .map: "set on the map"
        case .unknown: nil
        }
    }

    /// "You’ve logged it twice. First on 10 Jan 2026."; nil for the only time.
    static func sightings(_ dates: [Date]) -> String? {
        guard dates.count > 1, let first = dates.min() else { return nil }
        let times = dates.count == 2 ? "twice" : "\(dates.count.formatted()) times"
        return "You’ve logged it \(times). First on \(first.formatted(.dateTime.day().month(.abbreviated).year()))."
    }
}
