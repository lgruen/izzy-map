import IzzyKit
import SwiftUI

/// One logged plant (the page Izzy approved, 2026-12-26): her photo, what
/// it is, whether that is right, where it grew, her note and tags, and what
/// else it could have been. Everything is edited in place.
struct PlantLogPage: View {
    let model: AppModel
    let store: PinStore
    let plantID: UUID
    /// Opens the guide's plant sheet.
    let openPlant: (PlantLogSheet) -> Void
    /// The plant is no longer in the log: this page has nothing to show.
    let gone: () -> Void

    @State private var photo: UIImage?
    @State private var viewerID = UUID()
    @State private var viewerPage = 0
    /// The community mapped at its spot (looked up when shown, so it always
    /// speaks for the map on this device).
    @State private var community: String?
    @FocusState private var noteFocused: Bool
    @Environment(\.displayScale) private var scale
    @Environment(\.horizontalSizeClass) private var widthClass

    private var library: PlantLibrary { .shared }

    var body: some View {
        ScrollView {
            if let plant = store.plant(plantID) { content(plant) }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let plant = store.plant(plantID) { tools(plant) } }
        .sheet(isPresented: Binding(get: { model.plantNaming }, set: { model.plantNaming = $0 })) {
            if let plant = store.plant(plantID) { PlantNamePicker(store: store, plant: plant) { model.plantNaming = false } }
        }
        .fullScreenCover(isPresented: Binding(
            get: { model.photoViewer == viewerID },
            set: { if !$0, model.photoViewer == viewerID { model.photoViewer = nil } }
        )) {
            if let plant = store.plant(plantID) {
                PhotoViewer(model: model, title: plant.typesetName, photos: viewerPhotos(plant), page: $viewerPage)
            }
        }
        .task { _ = await library.load() }
        .task(id: PlaceKey(store.plant(plantID))) { await findCommunity() }
        .task(id: plantID) {
            guard let id = store.plant(plantID)?.photo?.id else { return }
            let image = await PinStore.plantPhoto(id, in: store.container, pixels: Int(700 * scale))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { photo = image }
        }
        .onChange(of: store.plant(plantID) == nil) { _, missing in if missing { gone() } }
        // (opened for a plant deleted since: straight back)
        .onAppear { if store.plant(plantID) == nil { gone() } }
        .onDisappear {
            model.plantNaming = false
            store.flush()
        }
        .accessibilityIdentifier("plant-log-page")
    }

    private func content(_ plant: LoggedPlant) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(plant)
            VStack(alignment: .leading, spacing: 24) {
                names(plant)
                verdict(plant)
                whereItGrew(plant)
                note(plant)
                PlantTagEditor(store: store, plant: plant)
                others(plant)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .frame(maxWidth: widthClass == .regular ? 620 : .infinity, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    // MARK: Photo and names

    private func header(_ plant: LoggedPlant) -> some View {
        // the framed square at once, the whole photo over it when decoded
        Color(uiColor: .tertiarySystemFill)
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay {
                if let image = photo ?? store.plantThumbnail(plant) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
            .modifier(OpensViewer {
                guard model.photoViewer == nil else { return }
                viewerPage = 0
                model.photoViewer = viewerID
            })
            .accessibilityLabel("Your photo")
            .accessibilityIdentifier("plant-log-photo")
    }

    private func viewerPhotos(_ plant: LoggedPlant) -> [ViewerPhoto] {
        guard let id = plant.photo?.id else { return [] }
        let quick = photo ?? store.plantThumbnail(plant), container = store.container
        return [ViewerPhoto(id: id.uuidString, caption: PlantLogText.whenAndHow(plant), quick: { quick },
                            load: { await PinStore.plantPhoto(id, in: container, pixels: $0) })]
    }

    private func names(_ plant: LoggedPlant) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(plant.typesetName)
                .font(.title2)
                .fontDesign(.serif)
                .foregroundStyle(DesignColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("plant-log-name")
            if let common = plant.commonHeadline {
                Text(common).font(.title3).foregroundStyle(DesignColor.ink)
            }
            if let line = PlantLogText.sightings(store.sightings(of: plant).map(\.takenAt)) {
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(DesignColor.secondaryInk)
                    .padding(.top, 2)
            }
            if let guide = guide(plant.speciesName, key: plant.candidateList.first { $0.name == plant.speciesName }?.key) {
                Button { openPlant(sheet(guide, plant)) } label: {
                    Label("About this plant", systemImage: "leaf").frame(minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(DesignColor.ink)
                .foregroundStyle(Color(uiColor: .systemBackground))
                .padding(.top, 8)
                .accessibilityIdentifier("plant-log-about")
            } else if plant.speciesName != nil, library.catalog != nil {
                Text("Not in the Understorey Network guide")
                    .font(.footnote)
                    .foregroundStyle(DesignColor.secondaryInk)
                    .padding(.top, 2)
            }
        }
    }

    /// The guide's profile for a name: its own, else its species'.
    private func guide(_ name: String?, key: String? = nil) -> Plant? {
        guard let catalog = library.catalog, let name else { return nil }
        // (the key: the identifier's own match, whatever the spelling)
        return catalog.plants.first { $0.name == name } ?? key.flatMap { catalog.plant(for: $0) } ?? catalog.plant(for: name)
    }

    private func sheet(_ guide: Plant, _ plant: LoggedPlant) -> PlantLogSheet {
        // the sheet's records and mini-map are Tasmania's
        let here = Self.inTasmania(plant)
        return PlantLogSheet(id: guide.id, key: guide.species ?? guide.name, latitude: here ? plant.lat : nil, longitude: here ? plant.lon : nil)
    }

    private static func inTasmania(_ plant: LoggedPlant) -> Bool {
        guard let lat = plant.lat, let lon = plant.lon else { return false }
        return PlantIDModel.inTasmania(GeoPoint(longitude: lon, latitude: lat))
    }

    // MARK: Is it right?

    private func verdict(_ plant: LoggedPlant) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(PlantVerdictText.title(plant))
                .font(.headline)
                .foregroundStyle(DesignColor.ink)
            Text(PlantVerdictText.line(plant))
                .font(.subheadline)
                .foregroundStyle(DesignColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("plant-log-verdict")
            HStack(spacing: 8) {
                switch (plant.verdictKind, plant.answerKind) {
                case (.open, .species):
                    GetButton(title: "Yes, that’s it") { store.setPlantVerdict(plant, right: true) }
                        .accessibilityIdentifier("plant-log-right")
                    GetButton(title: "Something else") { model.plantNaming = true }
                        .accessibilityIdentifier("plant-log-other")
                case (.open, _):
                    GetButton(title: "Name it") { model.plantNaming = true }
                        .accessibilityIdentifier("plant-log-other")
                default:
                    GetButton(title: "Change") { model.plantNaming = true }
                        .accessibilityIdentifier("plant-log-other")
                    GetButton(title: "Not sure after all") { store.setPlantVerdict(plant, right: false) }
                }
            }
        }
    }

    // MARK: Where it grew

    private func whereItGrew(_ plant: LoggedPlant) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where it grew").font(.headline).foregroundStyle(DesignColor.ink)
            if let code = community {
                let known = model.communities[code]
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    KeyBox(hex: known?.color, opacity: 1)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                    CodeText(code: code)
                    Text(BotanicalNames.attributed(known.map { Community.stripCodePrefix($0.name) } ?? code))
                        .fontDesign(.serif)
                        .foregroundStyle(DesignColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("plant-log-community")
                // most mapped patches are ~100 m across: say so rather than
                // name the neighbour with confidence
                if let accuracy = plant.accuracy, accuracy > 50 {
                    Text("The position is rough, so it may have grown in a community next to this one.")
                        .font(.footnote)
                        .foregroundStyle(DesignColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                if plant.lat == nil {
                    Text("Place unknown: the photo doesn’t say where it was taken.")
                        .accessibilityIdentifier("plant-log-no-place")
                } else if !plant.placeName.line.isEmpty {
                    Text(plant.placeName.line)
                }
                Text(PlantLogText.whenAndHow(plant)).monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(DesignColor.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if plant.lat != nil {
                    // (the map is Tasmania's)
                    if Self.inTasmania(plant) {
                        GetButton(title: "Show on map") { model.showPlant(plantID) }
                            .accessibilityIdentifier("plant-log-show")
                    }
                    GetButton(title: "Move") { model.startPlacingPlant(plantID) }
                } else {
                    GetButton(title: "Set on the map") { model.startPlacingPlant(plantID) }
                        .accessibilityIdentifier("plant-log-set-place")
                }
            }
        }
    }

    private struct PlaceKey: Equatable {
        let latitude: Double?, longitude: Double?
        init(_ plant: LoggedPlant?) {
            latitude = plant?.lat
            longitude = plant?.lon
        }
    }

    private func findCommunity() async {
        guard let plant = store.plant(plantID), let lat = plant.lat, let lon = plant.lon,
              let url = model.data.url(for: .tasveg) else { community = nil; return }
        let code = await Task.detached(priority: .userInitiated) {
            try? PMTilesReader(url: url).polygonValue("VEGCODE", layer: "tasveg", longitude: lon, latitude: lat)
        }.value
        guard !Task.isCancelled else { return }
        community = code
    }

    // MARK: Note

    private func note(_ plant: LoggedPlant) -> some View {
        TextField("Note", text: Binding(get: { plant.note }, set: { store.setPlantNote(plant, $0) }),
                  prompt: Text("Add a note").foregroundStyle(DesignColor.secondaryInk), axis: .vertical)
            .font(.body)
            .foregroundStyle(DesignColor.ink)
            .lineLimit(2 ... 12)
            .focused($noteFocused)
            .padding(12)
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(DesignColor.keyline, lineWidth: 0.5) }
            .accessibilityIdentifier("plant-log-note")
    }

    // MARK: What else it could be

    @ViewBuilder private func others(_ plant: LoggedPlant) -> some View {
        let list = plant.candidateList.filter { $0.name != plant.speciesName && $0.p >= 0.005 }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(plant.speciesName == nil ? "Closest matches" : "It could also have been")
                    .font(.headline)
                    .foregroundStyle(DesignColor.ink)
                    .padding(.bottom, 4)
                ForEach(list, id: \.name) { c in
                    if let guide = guide(c.name, key: c.key) {
                        Button { openPlant(sheet(guide, plant)) } label: { LoggedCandidateRow(candidate: c, opens: true) }
                            .buttonStyle(.plain)
                            .hoverEffect(.highlight)
                    } else {
                        LoggedCandidateRow(candidate: c, opens: false)
                    }
                    Divider()
                }
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private func tools(_ plant: LoggedPlant) -> some ToolbarContent {
        if noteFocused {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { noteFocused = false }
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis") {
                    Button(plant.lat == nil ? "Set the place on the map" : "Move on the map", systemImage: "mappin.and.ellipse") {
                        model.startPlacingPlant(plantID)
                    }
                    // (Recently deleted keeps it for 30 days: nothing to confirm)
                    Button("Delete", systemImage: "trash", role: .destructive) { store.deletePlant(plant) }
                        .accessibilityIdentifier("plant-log-delete")
                }
                .accessibilityIdentifier("plant-log-more")
            }
        }
    }
}

/// Another match, as it was offered: its reference photo with the credit
/// under the name, and the share it had then.
private struct LoggedCandidateRow: View {
    let candidate: LoggedCandidate
    let opens: Bool

    var body: some View {
        let ref = PlantIDRefPhotos.shared.photo(for: -1, name: candidate.name)
        HStack(alignment: .top, spacing: 12) {
            if let ref {
                RefPhotoImage(photo: ref, side: 52, showsCaption: false)
            } else {
                Rectangle().fill(Color(uiColor: .tertiarySystemFill))
                    .overlay { Text(candidate.name.prefix(1)).font(.title2).fontDesign(.serif).italic().foregroundStyle(DesignColor.secondaryInk) }
                    .frame(width: 52, height: 52)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(BotanicalNames.species(candidate.name)).fontDesign(.serif).foregroundStyle(DesignColor.ink)
                if let common = candidate.common, !common.isEmpty {
                    Text(common).font(.subheadline).foregroundStyle(DesignColor.secondaryInk)
                }
                if let ref {
                    Text([ref.caption, ref.attribution].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(DesignColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(PlantIDResults.percent(candidate.p)).font(.subheadline).monospacedDigit().foregroundStyle(DesignColor.secondaryInk)
            if opens {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(DesignColor.secondaryInk)
                    .padding(.top, 3)
            }
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The "Is it right?" section's words. IzzyMap's own answer stays in sight
/// whatever she decides.
enum PlantVerdictText {
    static func title(_ plant: LoggedPlant) -> String {
        switch plant.verdictKind {
        case .open: plant.answerKind == .species ? "Is it right?" : "Do you know it?"
        case .right: "You confirmed it"
        case .other: "Your name for it"
        }
    }

    static func line(_ plant: LoggedPlant) -> String {
        let share = PlantIDResults.percent(plant.p)
        let said = switch plant.answerKind {
        case .species: plant.verdictKind == .other ? "IzzyMap said \(plant.name), \(share)." : "IzzyMap said \(share)."
        case .genus: "IzzyMap named only the genus \(plant.name), \(share)."
        case .unsure: "IzzyMap wasn’t sure."
        }
        return plant.verdictKind == .open && plant.answerKind == .species ? said + " It’s your call." : said
    }
}

// MARK: - Tags

/// Her tags as chips (a tap takes one off), a field for more, and the tags
/// she already uses as one-tap suggestions while typing.
struct PlantTagEditor: View {
    let store: PinStore
    let plant: LoggedPlant
    @State private var adding = false
    @State private var typed = ""
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        editor
            // going back, swiping the sheet away, leaving the app: what was
            // typed is kept
            .onDisappear { if !typed.isEmpty { add(typed) } }
            .onChange(of: scenePhase) { _, phase in if phase != .active, !typed.isEmpty { add(typed) } }
    }

    @ViewBuilder private var editor: some View {
        let tags = plant.tagList
        VStack(alignment: .leading, spacing: 4) {
            Text("Tags").font(.headline).foregroundStyle(DesignColor.ink)
            FlowLayout(spacing: 8, lineSpacing: 0) {
                ForEach(tags, id: \.self) { tag in
                    Button { store.setPlantTags(plant, tags.filter { $0 != tag }) } label: { TagChip(tag: tag, removes: true) }
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                        .accessibilityLabel("Remove tag \(tag)")
                        .accessibilityIdentifier("plant-tag-\(tag)")
                }
                if !adding {
                    GetButton(title: "Add tag") {
                        adding = true
                        focused = true
                    }
                    .accessibilityIdentifier("plant-tag-add")
                }
            }
            if adding {
                TextField("Tag", text: $typed, prompt: Text("wet feet, red flowers…").foregroundStyle(DesignColor.secondaryInk))
                    .font(.body)
                    .foregroundStyle(DesignColor.ink)
                    .focused($focused)
                    .submitLabel(.done)
                    .textInputAutocapitalization(.never)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(DesignColor.keyline, lineWidth: 0.5) }
                    .onSubmit { add(typed) }
                    // tapped away: what was typed is kept, not lost
                    .onChange(of: focused) { _, on in if !on { add(typed) } }
                    .accessibilityIdentifier("plant-tag-field")
                let suggestions = suggestions(tags)
                if !suggestions.isEmpty {
                    FlowLayout(spacing: 8, lineSpacing: 0) {
                        ForEach(suggestions, id: \.self) { tag in
                            Button { typed = ""; store.setPlantTags(plant, PlantTags.adding(tag, to: plant.tagList)) } label: { TagChip(tag: tag) }
                                .buttonStyle(.plain)
                                .hoverEffect(.highlight)
                                .accessibilityIdentifier("plant-tag-suggestion-\(tag)")
                        }
                    }
                }
            }
        }
    }

    private func suggestions(_ have: [String]) -> [String] {
        let start = typed.trimmingCharacters(in: .whitespaces)
        return Array(store.plantTags.filter { tag in
            !have.contains { PlantTags.same($0, tag) } && (start.isEmpty || PlantDiary.matches(start, fields: [tag]))
        }.prefix(8))
    }

    private func add(_ text: String) {
        // (deleted meanwhile: nothing to tag)
        guard store.plant(plant.id) != nil else { return }
        store.setPlantTags(plant, PlantTags.adding(text, to: plant.tagList))
        typed = ""
        adding = false
    }
}

// MARK: - Naming

/// "Something else": the other matches first, then any plant of the guide
/// by botanical or common name, or the name exactly as she types it.
struct PlantNamePicker: View {
    let store: PinStore
    let plant: LoggedPlant
    let close: () -> Void
    @State private var query = ""

    var body: some View {
        let typed = query.trimmingCharacters(in: .whitespaces)
        NavigationStack {
            PinsList {
                if typed.isEmpty {
                    Section {
                        ForEach(plant.candidateList, id: \.name) { row($0.name, $0.common) }
                    } header: { Text("IzzyMap’s matches").panelHeader() }
                        .panelRows()
                } else {
                    Section {
                        ForEach(found(typed), id: \.id) { row($0.name, $0.common) }
                        Button { choose(typed, nil) } label: {
                            Text("Use “\(typed)”").foregroundStyle(DesignColor.ink).frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("plant-name-typed")
                    }
                    .panelRows()
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Botanical or common name")
            .autocorrectionDisabled()
            .navigationTitle("What is it?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
            }
        }
        .presentationSizing(.form)
        .task { _ = await PlantLibrary.shared.load() }
        .accessibilityIdentifier("plant-name-picker")
    }

    private func found(_ typed: String) -> [Plant] {
        Array((PlantLibrary.shared.catalog?.plants ?? []).lazy
            .filter { PlantDiary.matches(typed, fields: [$0.name, $0.common ?? ""]) }
            .prefix(20))
    }

    private func row(_ name: String, _ common: String?) -> some View {
        Button { choose(name, common) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(BotanicalNames.species(name)).fontDesign(.serif).foregroundStyle(DesignColor.ink)
                if let common, !common.isEmpty { Text(common).font(.subheadline).foregroundStyle(DesignColor.secondaryInk) }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("plant-name-\(name)")
    }

    private func choose(_ name: String, _ common: String?) {
        store.namePlant(plant, name, common: common)
        close()
    }
}
