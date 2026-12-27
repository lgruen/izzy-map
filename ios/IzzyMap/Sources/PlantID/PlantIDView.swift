import CoreLocation
import IzzyKit
import os
import PhotosUI
import SwiftUI

/// What the Identify screen's navigation stack can push.
nonisolated enum PlantIDRoute: Hashable, Sendable {
    /// The existing plant sheet (a label with an Understorey Network profile).
    case plant(id: Int, key: String)
    /// A label without a UN profile: name, family, the iNaturalist link.
    case noProfile(label: Int)
    case credits
    /// The plant log, one of its plants, its Recently deleted.
    case log
    case logged(UUID)
    case logSheet(PlantLogSheet)
    case logDeleted
    /// The hidden pack Diagnostics (long-press "Model & training photos").
    case diagnostics
}

/// Identify a plant (docs/NATIVE_PLAN.md §4, DESIGN.md "Plant ID"): take
/// or pick a photo → frame the plant in a square → the answer ladder, her
/// crop beside each candidate's photo. Everything runs on the device; the
/// model (`Pack.identifier`) loads when this screen opens and goes when
/// it closes.
struct PlantIDView: View {
    let model: AppModel
    @State private var session = PlantIDSession()
    @State private var path: [PlantIDRoute] = []
    @Environment(\.dismiss) private var dismiss

    private var packs: PackStore { model.shared.packs }
    private var source: PlantIDSource? { PlantIDSession.source(packs: packs) }
    private var presence: PlantIDModelPresence { .of(hasSource: source != nil, resolved: packs.isResolved, chip: PlantIDEncoder.chip) }

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle(session.step == .result ? "Suggestions" : "Identify a Plant")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) { dismiss() }
                            .accessibilityIdentifier("plant-id-close")
                    }
                    if session.step != .capture {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("New Photo", systemImage: "camera") { session.retake() }
                                .accessibilityIdentifier("plant-id-new-photo")
                        }
                    }
                }
                .navigationDestination(for: PlantIDRoute.self) { route in
                    destination(route)
                }
        }
        // Escape: plant sheet / credits → the suggestions, then closes
        .modalEscape(model, depth: path.count + (model.plantNaming ? 1 : 0)) {
            if model.plantNaming { model.plantNaming = false } else if !path.isEmpty { path.removeLast() }
        }
        .onAppear {
            PlantIDOpenTiming.appeared()
            session.use(source)
            PlantIDRefPhotos.shared.use(packs: packs)
        }
        .onChange(of: source) { _, new in session.use(new) }
        .onChange(of: packs.refPhotos) { _, _ in PlantIDRefPhotos.shared.use(packs: packs) }
        // not while the camera covers Identify: that is still Identify
        .onDisappear { if !session.cameraOpen { session.close() } }
        // DESIGN.md "Haptics": success only for a species; a genus gets a
        // selection tick; "not sure" gets nothing (the system setting rules)
        .sensoryFeedback(trigger: session.resultCount) { _, _ in
            switch session.result?.answer {
            case .species: .success
            case .genus: .selection
            default: nil
            }
        }
        #if DEBUG
        .task { await debugLaunch() }
        #endif
    }

    @ViewBuilder private var content: some View {
        switch session.step {
        case .capture:
            PlantIDCapture(session: session, packs: packs, presence: presence, log: model.plantLog,
                           openLogged: { path.append(.logged($0)) }, openLog: { path.append(.log) },
                           fix: { model.usableFix },
                           showCredits: { path.append(.credits) }, showDiagnostics: { path.append(.diagnostics) })
        case .framing, .identifying:
            PlantIDFraming(session: session, packs: packs, presence: presence)
        case .result:
            if let result = session.result {
                PlantIDResults(model: model, session: session, result: result) { route in path.append(route) }
            }
        case let .failed(message):
            ContentUnavailableView {
                Label("Couldn’t identify this photo", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
                    .foregroundStyle(DesignColor.secondaryInk)
            } actions: {
                Button("Try Again") { session.identify() }
                    .buttonStyle(.borderedProminent)
                    .tint(DesignColor.ink)
                Button("Frame Again") { session.reframe() }
            }
        }
    }

    @ViewBuilder private func destination(_ route: PlantIDRoute) -> some View {
        switch route {
        case let .plant(id, key):
            // the sheet's records and mini-map are Tasmania's: a mainland
            // place would only ring a point off the map
            let here = session.place.point.flatMap { PlantIDModel.inTasmania($0) ? $0 : nil }
            PlantSheet(model: model, plantID: id, key: key,
                       context: PlantContext(code: nil, latitude: here?.latitude, longitude: here?.longitude),
                       source: "plant-id-\(id)", onClose: { dismiss() })
                .navigationTitle("")
        case let .noProfile(label):
            if let l = session.label(label) {
                PlantIDNoProfile(model: model, session: session, label: l, crop: session.cropImage,
                                 p: session.result.flatMap { r in (r.candidates + r.genusSpecies).first { $0.label == label }?.p },
                                 ref: PlantIDRefPhotos.shared.photo(for: label, name: l.name))
            }
        case .log:
            if let log = model.plantLog {
                PlantLogList(store: log, open: { path.append(.logged($0)) }, openDeleted: { path.append(.logDeleted) })
            }
        case let .logged(id):
            if let log = model.plantLog {
                PlantLogPage(model: model, store: log, plantID: id, openPlant: { path.append(.logSheet($0)) },
                             gone: { if path.last == .logged(id) { path.removeLast() } })
            }
        case let .logSheet(sheet):
            PlantLogGuideSheet(model: model, sheet: sheet)
        case .logDeleted:
            if let log = model.plantLog { PlantLogDeleted(store: log) }
        case .credits:
            PlantIDCreditsView(source: source, presence: presence,
                               tables: { if case let .files(dir, _)? = source { dir } else { packs.plantIDDirectory } }())
        case .diagnostics:
            PackDiagnosticsView(packs: packs)
        }
    }

    #if DEBUG
    /// `-plantIDPhoto <path>`: start from that photo; `-plantIDAutoIdentify
    /// YES`: identify it straight away (screenshots); `-plantIDCrop
    /// x,y,w,h`: the framed square (unit coordinates).
    private func debugLaunch() async {
        let d = UserDefaults.standard
        guard session.photo == nil, let file = d.string(forKey: "plantIDPhoto"), !file.isEmpty else { return }
        let url = URL(filePath: file)
        guard let photo = try? await Task.detached(operation: { try PlantIDPhoto.decode(Data(contentsOf: url)) }).value
        else { return }
        session.accept(photo)
        if let raw = d.string(forKey: "plantIDCrop") {
            let v = raw.split(separator: ",").compactMap { Double($0) }
            if v.count == 4 { session.crop = CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) }
        }
        guard d.bool(forKey: "plantIDAutoIdentify") else { return }
        while !session.hasModel { try? await Task.sleep(for: .milliseconds(100)) }
        session.identify()
    }
    #endif
}

/// Whether the identifier is on this device. After a launch the packs are
/// looked up first (`PackStore.isResolved`); until then every pack reads
/// "not installed", which means "not known yet": Identify opened in those
/// moments said "isn't on this iPhone yet · Get the model" about a model
/// that was there (iPhone, 2026-12-26).
nonisolated enum PlantIDModelPresence: Equatable, Sendable {
    case here
    /// The packs are still being looked up: never call the model missing.
    case checking
    /// Looked up, and not usable here: `PlantIDModelStatus` says why.
    case missing
    /// This device's chip has no encoder pack (`EncoderFiles`): no download
    /// helps, an app update has to add it.
    case unsupported(chip: String)

    var isUnsupported: Bool { if case .unsupported = self { true } else { false } }

    static func of(hasSource: Bool, resolved: Bool, chip: String?) -> Self {
        hasSource ? .here : Pack.encoder(chip: chip) == nil ? .unsupported(chip: chip ?? "unknown") : resolved ? .missing : .checking
    }
}

// MARK: - Capture

/// Step 1: the camera or a photo from the library.
struct PlantIDCapture: View {
    let session: PlantIDSession
    let packs: PackStore
    let presence: PlantIDModelPresence
    /// The plant log (nil while it is switched off) and the ways into it.
    var log: PinStore? = nil
    var openLogged: (UUID) -> Void = { _ in }
    var openLog: () -> Void = {}
    /// Where the map has her now: a photo taken here is taken there.
    var fix: () -> CLLocation? = { nil }
    let showCredits: () -> Void
    var showDiagnostics: () -> Void = {}
    @State private var pick: PhotosPickerItem?
    @State private var showCamera = false
    @State private var loading = false
    @ScaledMetric(relativeTo: .largeTitle) private var glyph = 64

    /// Asked once per run (it was asked on every body evaluation: a device
    /// query, on the main thread, while the sheet opened).
    private static let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
    private var cameraAvailable: Bool { Self.hasCamera }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    LeafViewfinder(pointSize: glyph)
                        .foregroundStyle(DesignColor.ink)
                        .padding(.top, 24)
                    Text("Identify a plant")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(DesignColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    if !presence.isUnsupported {
                        Text("Take or choose a photo of a plant, and IzzyMap will suggest what it is. It works offline.")
                            .font(.body)
                            .foregroundStyle(DesignColor.secondaryInk)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                }
                if case let .unsupported(chip) = presence {
                    PlantIDUnsupported(chip: chip)
                        .frame(maxWidth: 420)
                } else {
                    VStack(spacing: 12) {
                        if cameraAvailable {
                            Button {
                                session.cameraOpen = true
                                showCamera = true
                            } label: {
                                Label("Take a Photo", systemImage: "camera")
                                    .frame(maxWidth: 320, minHeight: 36)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DesignColor.ink)
                            .foregroundStyle(Color(uiColor: .systemBackground))
                            .accessibilityIdentifier("plant-id-camera")
                        }
                        libraryButton
                    }
                    .controlSize(.large)
                }
                if loading {
                    ProgressView("Opening the photo…")
                }
                if let error = session.photoError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(DesignColor.secondaryInk)
                }
                // (nothing while checking: the photo comes first anyway)
                if presence == .missing {
                    PlantIDModelStatus(packs: packs)
                        .frame(maxWidth: 420)
                } else if presence == .here, PlantIDGettingReady.shows(session) {
                    PlantIDGettingReady()
                        .frame(maxWidth: 420)
                }
                if let log { RecentPlants(store: log, open: openLogged, seeAll: openLog) }
                Button(action: showCredits) {
                    Label("Model & training photos", systemImage: "info.circle")
                        .font(.footnote)
                }
                .foregroundStyle(DesignColor.secondaryInk)
                // hidden: what the system and the app think of each pack
                .simultaneousGesture(LongPressGesture(minimumDuration: 1.2).onEnded { _ in showDiagnostics() })
                .accessibilityIdentifier("plant-id-credits")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .fullScreenCover(isPresented: $showCamera) {
            PlantIDCamera { image, metadata in
                showCamera = false
                session.cameraOpen = false
                guard let image else { return }
                let metadata = metadata.map(PinStore.CameraMetadata.init)
                let taken = PlantIDPhoto.shutterDate(metadata) ?? Date()
                let at = fix().flatMap { PlantIDSession.names($0, at: taken) ? $0 : nil }
                load { try PlantIDPhoto.decode(camera: image, metadata: metadata, date: taken, fix: at) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            pick = nil
            loading = true
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw PlantIDPhoto.DecodeError.notAnImage
                    }
                    load { try PlantIDPhoto.decode(data) }
                } catch {
                    loading = false
                    session.reject(Self.unopened(online: Connectivity.shared.online))
                }
            }
        }
    }

    /// The picker gave no photo. Offline the likely reason is "Optimise
    /// iPhone Storage": the full photo is only in iCloud.
    static func unopened(online: Bool) -> String {
        online ? "This photo couldn’t be opened. Try another one."
            : "This photo couldn’t be opened. It may be in iCloud. Try again when you’re online, or choose another photo."
    }

    private var label: some View {
        Label("Choose a Photo", systemImage: "photo.on.rectangle")
            .frame(maxWidth: 320, minHeight: 36)
    }

    @ViewBuilder private var libraryButton: some View {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "plantIDPickStub") {
            // UI tests: the system picker runs in another process; this
            // stands in with a drawn (synthetic) photo
            Button { load { try PlantIDPhoto.decode(PlantIDTestPhoto.png()) } } label: { label }
                .buttonStyle(.bordered)
                .tint(DesignColor.ink)
                .accessibilityIdentifier("plant-id-library")
        } else {
            picker
        }
        #else
        picker
        #endif
    }

    private var picker: some View {
        PhotosPicker(selection: $pick, matching: .images, preferredItemEncoding: .current) {
            Label("Choose a Photo", systemImage: "photo.on.rectangle")
                .frame(maxWidth: 320, minHeight: 36)
        }
            .buttonStyle(.bordered)
            .tint(DesignColor.ink)
            .accessibilityIdentifier("plant-id-library")
    }

    /// Decodes off the main thread, then frames it.
    private func load(_ decode: @escaping @Sendable () throws -> PlantIDPhoto) {
        loading = true
        session.photoError = nil
        Task {
            do {
                let photo = try await Task.detached(priority: .userInitiated) { try decode() }.value
                loading = false
                session.accept(photo)
            } catch {
                loading = false
                session.reject(error.localizedDescription)
            }
        }
    }
}

/// This chip has no encoder pack: said plainly instead of photo buttons
/// that lead nowhere.
struct PlantIDUnsupported: View {
    let chip: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Plant identification isn’t available on this \(DeviceNoun.current)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DesignColor.ink)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(DesignColor.secondaryInk)
            }
            Text(DeviceNoun.current == "iPad" ? "This version of IzzyMap can’t identify plants on this iPad model. Everything else works as usual."
                : "This version of IzzyMap doesn’t support this iPhone model. Check TestFlight for an update. Everything else works as usual.")
                .font(.footnote)
                .foregroundStyle(DesignColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay { Rectangle().strokeBorder(DesignColor.keyline.opacity(0.5), lineWidth: 0.5) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plant-id-unsupported")
        .onAppear {
            Logger(subsystem: "org.gruenschloss.izzymap", category: "PlantID").fault("no encoder pack for chip \(chip, privacy: .public)")
        }
    }
}

/// The one-time preparation after a download (or an iOS update): why the
/// first answer takes longer. The photo can be taken meanwhile.
struct PlantIDGettingReady: View {
    static func shows(_ session: PlantIDSession) -> Bool {
        PlantIDPreparation.shared.isRunning || (session.preparing && session.firstLoad)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Plant identification is getting ready. This is only needed after a download or an update. You can take or choose a photo now.")
                .font(.footnote)
                .foregroundStyle(DesignColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plant-id-getting-ready")
    }
}

/// "The model isn't here yet" with a one-tap Get (the packs come with the
/// install, so this mostly shows their progress). Two packs, one message:
/// about the one that needs something, else the one still coming.
struct PlantIDModelStatus: View {
    let packs: PackStore

    private var missing: [Pack] { Pack.identifier.filter { !packs.state($0).isInstalled } }

    private var pack: Pack {
        func first(_ of: (Pack) -> Bool) -> Pack? { missing.first(where: of) }
        return first { packs.unusable[$0] != nil }
            ?? first { if case .failed = packs.state($0) { !packs.state($0).isUnreadable } else { false } }
            ?? first { packs.state($0).isUnreadable }
            ?? first { packs.state($0) == .unpublished } ?? first { packs.state($0) == .paused }
            ?? first { if case .downloading = packs.state($0) { !packs.state($0).isFinishing } else { false } }
            ?? first { packs.state($0).isFinishing } ?? missing.first ?? .plantid
    }

    /// A tap also moves one that waits behind the maps to the front.
    private func getMissing() {
        for p in missing.reversed() where !packs.state(p).isUnreadable && !packs.state(p).isFinishing { if packs.queuePosition(p) != nil { packs.resume(p) } else { packs.fetch(p) } }
    }

    private var waitsForMaps: Bool { packs.queuePosition(pack) != nil }

    var body: some View {
        let state = packs.state(pack)
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(headline(state))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DesignColor.ink)
            } icon: {
                // the states' one icon language (App/FirstLaunch.swift)
                Image(systemName: symbol(state))
                    .foregroundStyle(DesignColor.secondaryInk)
            }
            Text(detail(state))
                .font(.footnote)
                .foregroundStyle(DesignColor.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            switch state {
            case let .downloading(f):
                if let f, !state.isFinishing {
                    ProgressView(value: f)
                        .tint(DesignColor.ink)
                        .accessibilityLabel("Downloading, \(Int(f * 100)) percent")
                } else {
                    ProgressView().tint(DesignColor.ink)
                }
            case .failed where state.isUnreadable && unusable == nil:
                Button("Try Again") {
                    for p in missing where packs.state(p).isUnreadable { packs.openAgain(p) }
                }
                .buttonStyle(.bordered)
                .tint(DesignColor.ink)
                .accessibilityIdentifier("plant-id-open-again")
            case .notInstalled, .failed:
                // an unusable pack: no request can help (the detail says the fix)
                if packs.canFetch, unusable == nil {
                    Button {
                        getMissing()
                    } label: {
                        Label(getTitle, systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DesignColor.ink)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .accessibilityIdentifier("plant-id-get-model")
                }
            case .paused:
                Button("Resume") { packs.resume(pack) }
                    .buttonStyle(.bordered)
                    .tint(DesignColor.ink)
            case .unpublished:
                // the catalogue on the device may predate the upload: a tap
                // asks the server again (PackStore refreshes it on "not found")
                if packs.canFetch {
                    Button("Check Again") { getMissing() }
                        .buttonStyle(.bordered)
                        .tint(DesignColor.ink)
                        .accessibilityIdentifier("plant-id-check-again")
                }
            case .installed:
                EmptyView()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay { Rectangle().strokeBorder(DesignColor.keyline.opacity(0.5), lineWidth: 0.5) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plant-id-model-status")
    }

    private var getTitle: String {
        let bytes = missing.filter { !packs.state($0).isUnreadable && !packs.state($0).isFinishing }.reduce(0) { $0 + (packs.downloadSizes[$1] ?? PackSizes.nominal[$1] ?? 0) }
        return bytes > 0 ? "Download · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))" : "Download"
    }

    private func symbol(_ s: PackState) -> String {
        switch s {
        case .downloading, .installed: "leaf"
        case .paused: Connectivity.shared.online ? "pause.circle" : StateSymbol.offline
        case .failed: StateSymbol.failed
        case .notInstalled: StateSymbol.get
        case .unpublished: "clock"
        }
    }

    /// An older model on the device (v1), its replacement on its way.
    private var updating: Bool { packs.outdated.contains(pack) }

    /// Here, but unusable (cut short, or iOS won't open it).
    private var unusable: PackStore.Unusable? { packs.unusable[pack] }

    private func headline(_ s: PackState) -> String {
        switch unusable {
        case .incomplete?: return "Plant identification didn’t download correctly"
        case .blocked?: return "Plant identification can’t be opened"
        case .noSpace?: return "Plant identification needs more free space"
        case nil: break
        }
        if s.isFinishing { return "Getting plant identification ready…" }
        if s.isUnreadable { return "Plant identification can’t be opened yet" }
        if updating {
            if case let .downloading(f?) = s { return "Updating plant identification · \(StorageText.percent(f))" }
            return "Updating plant identification…"
        }
        return switch s {
        case let .downloading(f?): "Downloading plant identification · \(StorageText.percent(f))"
        case .downloading: "Downloading plant identification…"
        case .paused: "Download paused"
        case .failed: "Plant identification didn’t download"
        case .installed: "Plant identification is ready"
        case .notInstalled: waitsForMaps ? "Plant identification is waiting to download" : "Plant identification hasn’t downloaded yet"
        case .unpublished: "Plant identification isn’t available yet"
        }
    }

    private func detail(_ s: PackState) -> String {
        if unusable != nil {
            return "Go to Layers, then Offline maps & storage, to see how to fix it."
        }
        if s.isFinishing {
            return "The download has finished. You can take or choose a photo now, and identify it when it’s ready."
        }
        if s.isUnreadable {
            return "The download has finished, but it isn’t ready to open. Wait a moment, then try again."
        }
        if updating, s != .paused {
            return "You can take or choose a photo now, and identify it when the update has finished."
        }
        return switch s {
        case .downloading: "You can take or choose a photo now, and identify it when the download has finished."
        case .paused: Connectivity.shared.online ? "It will continue automatically." : "It will continue when you’re online."
        case let .failed(why): why
        case .installed: ""
        case .unpublished: "It will download automatically when it’s ready."
        case .notInstalled: packs.canFetch
            ? (waitsForMaps ? "It will start after the current download. Tap Download to start it sooner." : "After you download it, you can identify plants without an internet connection.")
            : "This test version can’t download it."
        }
    }
}

/// A plant the identifier knows but the Understorey Network has no page
/// for — most of the Australia-wide model's 22,000 natives, and the
/// Tasmanian model's mosses, weeds and spelling variants. Her photo is the
/// visual (there is no reference photo to show), then the name set
/// properly, the family and genus, and one honest line about the guide.
struct PlantIDNoProfile: View {
    let model: AppModel
    let session: PlantIDSession
    let label: PlantIDLabel
    var crop: UIImage?
    var p: Double?
    /// Its reference photo (refphotos pack), shown beside hers.
    var ref: PlantIDRefPhoto?
    @Environment(\.horizontalSizeClass) private var widthClass
    /// The full-screen viewer: her photo, then the reference.
    @State private var viewerID = UUID()
    @State private var viewerPage = 0

    private var viewerPhotos: [ViewerPhoto] {
        [ViewerPhoto.yours(session), ref.map { ViewerPhoto.reference($0, name: label.name) }].compactMap { $0 }
    }

    /// Opens the viewer on her photo (0) or the reference (1).
    private func openViewer(_ page: Int) {
        guard model.photoViewer == nil else { return }
        viewerPage = min(page, max(viewerPhotos.count - 1, 0))
        model.photoViewer = viewerID
    }

    private var explanation: String {
        label.isTasmanian
            ? "There’s no page for this plant. IzzyMap’s plant pages come from the Understorey Network Tasmania database, which doesn’t cover every species."
            : "There’s no page for this plant because IzzyMap’s plant pages only cover Tasmania. Compare your photo with the reference photo before you rely on the name."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let ref {
                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { geo in
                            let s = (geo.size.width - 8) / 2
                            HStack(spacing: 8) {
                                Group {
                                    if let crop {
                                        Image(uiImage: crop).resizable().aspectRatio(contentMode: .fill)
                                    } else {
                                        Rectangle().fill(Color(uiColor: .tertiarySystemFill))
                                    }
                                }
                                .frame(width: s, height: s)
                                .clipped()
                                .modifier(OpensViewer { openViewer(0) })
                                .accessibilityLabel("Your photo")
                                .accessibilityIdentifier("plant-id-noprofile-crop")
                                RefPhotoImage(photo: ref, side: s, label: label)
                                    .modifier(OpensViewer { openViewer(ViewerPhoto.yours(session) == nil ? 0 : 1) })
                                    .accessibilityIdentifier("plant-id-noprofile-ref")
                            }
                        }
                        .aspectRatio(2, contentMode: .fit)
                        HStack(alignment: .top, spacing: 8) {
                            Text("Your photo")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Reference")
                                RefPhotoCredit(photo: ref)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.caption)
                        .foregroundStyle(DesignColor.secondaryInk)
                    }
                    .frame(maxWidth: widthClass == .regular ? 620 : .infinity)
                } else if let crop {
                    Image(uiImage: crop)
                        .resizable()
                        .aspectRatio(1, contentMode: .fill)
                        .frame(maxWidth: widthClass == .regular ? 420 : .infinity)
                        .clipped()
                        .overlay { Rectangle().strokeBorder(DesignColor.keyline.opacity(0.5), lineWidth: 0.5) }
                        .overlay(alignment: .bottomLeading) {
                            Text("Your photo")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.45))
                                .padding(8)
                        }
                        .modifier(OpensViewer { openViewer(0) })
                        .accessibilityLabel("Your photo")
                        .accessibilityIdentifier("plant-id-noprofile-crop")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(BotanicalNames.species(label.name))
                        .font(.title2)
                        .fontDesign(.serif)
                        .foregroundStyle(DesignColor.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("plant-id-noprofile-name")
                    if let common = label.common.flatMap(CommonName.headline) {
                        Text(common)
                            .font(.title3)
                            .foregroundStyle(DesignColor.ink)
                    }
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                    if let family = label.family { fact("Family", Text(family)) }
                    fact("Genus", Text(label.genusName).italic().fontDesign(.serif))
                    if let p { fact("Match", Text(PlantIDResults.percent(p)).monospacedDigit()) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Not in the Understorey Network guide")
                        .font(.headline)
                        .foregroundStyle(DesignColor.ink)
                    Text(explanation)
                        .font(.body)
                        .foregroundStyle(DesignColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
                // a web link only while it can open
                if Connectivity.shared.online, let id = label.inat, let url = URL(string: "https://www.inaturalist.org/taxa/\(id)") {
                    Link(destination: url) {
                        Label("Photos on iNaturalist", systemImage: "arrow.up.right.square")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DesignColor.ink)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fullScreenCover(isPresented: Binding(
            get: { model.photoViewer == viewerID },
            set: { if !$0, model.photoViewer == viewerID { model.photoViewer = nil } }
        )) {
            PhotoViewer(model: model, title: BotanicalNames.species(label.name), photos: viewerPhotos, page: $viewerPage)
        }
        .accessibilityIdentifier("plant-id-noprofile")
    }

    private func fact(_ name: String, _ value: Text) -> some View {
        GridRow {
            Text(name)
                .font(.subheadline)
                .foregroundStyle(DesignColor.secondaryInk)
            value
                .font(.body)
                .foregroundStyle(DesignColor.ink)
        }
    }
}

#if DEBUG
enum PlantIDDebug {
    /// `-debugPlantID` opened Identify once this launch.
    static var opened = false
}
#endif
