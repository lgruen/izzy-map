import CoreLocation
import Foundation
import IzzyKit
import Observation
import os

/// A tapped TASVEG polygon, with the facts its tile carries.
nonisolated struct CommunitySelection: Equatable, Sendable {
    /// TASVEG community code, e.g. "DOB".
    let code: String
    /// Name without the "(DOB) " prefix.
    let name: String
    /// Official fill colour, "#rrggbb", when the code is in the table.
    let colorHex: String?
    var group: String?
    var structure: String?
    var notableTrees: String?
    var weeds: String?
    /// Where it was tapped (the "recorded near here" list, the mini-maps' ring).
    var latitude: Double?
    var longitude: Double?
}

/// A tapped significant tree (a point) or a tree group (an area).
nonisolated struct TreeSelection: Equatable, Sendable {
    /// Register reference, e.g. "D5".
    let ref: String
    /// Position-accuracy code.
    let accuracy: String
    let isArea: Bool
    /// Index into `TreesData.points` / `.areas`.
    let index: Int
}

/// A tapped soil polygon: its unit and the reconnaissance sheet that
/// mapped this polygon (a unit can span several sheets).
nonisolated struct SoilSelection: Equatable, Sendable {
    /// Unit code, case-sensitive ("BL" ≠ "Bl").
    let code: String
    /// Sheet key ("hobart"), from the tapped feature.
    let sheet: String?
}

/// What the tapped map feature is, for the panel's card.
nonisolated enum SelectedFeature: Equatable, Sendable {
    case community(CommunitySelection)
    /// A geology unit, by SYMB.
    case geology(String)
    /// A pre-1750 class, by MVS number.
    case pre1750(String)
    case soils(SoilSelection)
    /// The Soils overlay is on and the tap found no soil polygon: the
    /// card says the maps cover 11 sheets only (no outline to draw).
    case soilsUnmapped
    case tree(TreeSelection)
    /// A saved pin, by its record id (Pins/).
    case pin(UUID)
    /// A logged plant, by its record id (PlantLog/).
    case plant(UUID)
}

nonisolated struct FeatureSelection: Equatable, Identifiable, Sendable {
    let id = UUID()
    let feature: SelectedFeature

    /// A tree card belongs to the trees layer, every other card to the overlay.
    var isTree: Bool {
        if case .tree = feature { return true }
        return false
    }

    /// A pin card belongs to no layer: overlay and tree changes keep it.
    var isPin: Bool { pinID != nil }

    var pinID: UUID? {
        if case let .pin(id) = feature { return id }
        return nil
    }

    /// A logged plant's card (belongs to no layer either).
    var plantID: UUID? {
        if case let .plant(id) = feature { return id }
        return nil
    }

    /// The TASVEG code, for a community card.
    var communityCode: String? {
        if case let .community(c) = feature { return c.code }
        return nil
    }
}

/// Launch data shared by every window: the packs (observable: archives come
/// and go as packs install) and the bundled tables. Loaded once per process.
nonisolated struct AppData: Sendable {
    let packs: PackStore
    let tables: MapTables
    /// Detailed areas (the style draws their finished layers).
    let areas: AreaStore
    /// Saved pins and their projects (Pins/PinStore.swift); nil while
    /// `Features.pins` is off (the store is then never opened).
    let pins: PinStore?

    @MainActor init(packs: PackStore, tables: MapTables, areas: AreaStore, pins: PinStore?) {
        self.packs = packs
        self.tables = tables
        self.areas = areas
        self.pins = pins
    }

    /// Tests and previews: fixed archives, no areas, pins in memory
    /// (`pinsEnabled: false`: as with `Features.pins` off).
    @MainActor init(location: DataLocation, tables: MapTables, areas: AreaStore? = nil, pins: PinStore? = nil,
                    pinsEnabled: Bool = true) {
        let store = pinsEnabled
            ? pins ?? PinStore.inMemory(defaults: UserDefaults(suiteName: "izzymap-tests-\(UUID().uuidString)") ?? .standard)
            : nil
        self.init(packs: PackStore(fixed: location), tables: tables, areas: areas ?? AreaStore(directory: nil, backgroundTask: false),
                  pins: store)
    }

    /// The archives readable now.
    @MainActor var location: DataLocation { packs.location }
    /// Readers of the local season packs (for the coverage caption).
    @MainActor var seasonProbes: SeasonProbes { packs.seasonProbes }

    private static let logger = Logger(subsystem: "org.gruenschloss.izzymap", category: "App")

    /// Archives located, tables loaded (each table on its own: one missing
    /// file must not take the others down).
    @MainActor static func launch() -> AppData {
        var tables = MapTables()
        if let data = BundledData.inBundle() {
            func load<T>(_ name: String, _ body: () throws -> T) -> T? {
                do { return try body() } catch {
                    logger.fault("\(name, privacy: .public) unreadable: \(String(describing: error), privacy: .public)")
                    return nil
                }
            }
            tables.communities = load("communities") { try data.communities() } ?? [:]
            tables.geology = load("geology") { try data.geologyUnits() } ?? [:]
            tables.pre1750 = load("pre1750") { try data.pre1750Units() } ?? [:]
            tables.trees = load("trees") { try data.trees() }
            tables.soils = load("soils") { try data.soilUnits() }
            tables.soilsArchive = data.soilsArchive
            if tables.soilsArchive == nil { logger.fault("soils archive missing from the bundle") }
            tables.outline = load("outline") { try data.tasmaniaOutline() }
        } else {
            logger.fault("bundled data folder missing")
        }
        // the pins export's temporary .docx files from earlier sessions
        // and a Google token an earlier install left in the Keychain
        if Features.pins {
            PinExportFiles.cleanUp()
            GoogleInstallCheck.run()
        }
        return AppData(packs: PackStore.launch(), tables: tables, areas: .shared, pins: PinStore.launch(enabled: Features.pins))
    }
}

/// Map state that changes while the camera moves (up to 60 Hz). Kept out of
/// `AppModel` so only the views that show it (the grid pill, the credits
/// sheet, the map's accessibility value) re-render on a pan — not the root.
@Observable
final class MapLiveState {
    /// Map centre (of the uncovered map area), for the grid pill.
    var centre: CLLocationCoordinate2D?
    /// The map has settled: no camera transition, all visible tiles loaded
    /// (MapLibre's "did become idle"). Exposed to UI tests.
    var isIdle = false
    /// Style sources with a visible layer at the current zoom (credits sheet).
    var visibleSources: Set<String> = []
    /// Map zoom, written when the camera settles (season caption).
    var zoom: Double = 0
    /// While framing a detailed area: the frame's box on the ground,
    /// written by the map as it moves (the framing bar's live gauge).
    var framedBox: AreaBox?
    /// The setup card's box on screen (map view coordinates), while it shows.
    var draftRect: CGRect?
}

/// Which container holds the panel: the compact bottom sheet or the
/// regular-width floating card (RootView decides, by size class).
nonisolated enum PanelLayout: Sendable { case sheet, card }

/// A modal shown over the map, stamped with the layout it was opened in.
/// The sheet layout hosts modals on the panel sheet (the topmost presented
/// controller); the card layout on the root. When the layout switches, the
/// old host goes away with its modal — the new host never adopts a request
/// from the other layout, and `layoutChanged` clears it.
nonisolated struct ModalRequest: Identifiable, Equatable, Sendable {
    let presentation: Presentation
    let layout: PanelLayout
    var id: String { presentation.id }
}

/// What can be shown modally. One owner (the window's model) for all of them.
nonisolated enum Presentation: String, Identifiable, Sendable {
    case layers, plantID, attribution
    /// A framed area's setup: name, layers, detail, size (Next).
    case areaSetup
    /// Pins and their projects (Pins/PinsScreen.swift); only while
    /// `Features.pins` is on.
    case pins
    /// The plant log (PlantLog/PlantLogScreen.swift); only while
    /// `Features.plantLog` is on.
    case plantLog
    var id: String { rawValue }

    var title: String {
        switch self {
        case .layers: "Layers"
        case .plantID: "Identify a Plant"
        case .attribution: "Map Credits"
        case .areaSetup: "Detailed area"
        case .pins: "Pins"
        case .plantLog: "Plant log"
        }
    }
}

/// What Escape closes next: a modal, then the card, then a key row's
/// highlight, then nothing.
nonisolated enum EscapeStep: Equatable, Sendable {
    /// The full-screen document reader (over everything, so first).
    case closeDocument
    /// A plant sheet's photos full screen (over everything else).
    case closePhoto
    case dismiss(Presentation)
    /// One level back inside the modal (Storage → Layers, Key → Layers,
    /// plant sheet → suggestions).
    case modalBack
    /// Framing a detailed area: Cancel.
    case cancelFraming
    /// Moving a pin ("Tap the map at the new spot"): Cancel.
    case cancelPinMove
    /// A pin card's "New project…" form: close just that.
    case closeProjectForm
    /// One view back in the card's stack (plant sheet → group list → card).
    case back
    case closeCard
    case clearHighlight
    /// Search: the field's focus, then the result list, then the pin.
    case leaveSearchField
    case closeSearch
    case clearSearchPin

    var title: String {
        switch self {
        case .closeDocument: "Close Document"
        case .closePhoto: "Close Photo"
        case let .dismiss(presentation): "Close \(presentation.title)"
        case .modalBack: "Back"
        case .cancelFraming: "Cancel Framing"
        case .cancelPinMove: "Cancel Move"
        case .closeProjectForm: "Close New Project"
        case .back: "Back"
        case .closeCard: "Close Card"
        case .clearHighlight: "Clear Highlight"
        case .leaveSearchField: "Leave Search Field"
        case .closeSearch: "Close Search"
        case .clearSearchPin: "Clear Search Pin"
        }
    }
}

/// Time for the location rules, injectable so tests drive it.
struct LocationClock {
    var now: @MainActor () -> ContinuousClock.Instant
    var sleep: @MainActor (Duration) async throws -> Void

    static let live = LocationClock(now: { .now }, sleep: { try await Task.sleep(for: $0) })
}

/// One window's state, shared by its map, controls and panel. Every window
/// (iPad multi-window) has its own: two windows can show two areas.
@Observable
final class AppModel {
    let shared: AppData
    let map = MapLiveState()
    /// The window's documents: fetches, the reader, failures (Escape's first step).
    let documents = DocumentOpener()
    private let clock: LocationClock

    var data: DataLocation { shared.location }
    var tables: MapTables { shared.tables }
    var communities: CommunityTable { shared.tables.communities }

    // MARK: Layers

    /// What the map shows. Changing the overlay dismisses an overlay card (a
    /// vegetation answer over a geology map would lie) but never a tree
    /// card; toggling trees dismisses only a tree card.
    var layers: LayerState {
        didSet {
            guard layers != oldValue else { return }
            if layers.overlay != oldValue.overlay {
                keyHighlight = nil
                if let selection, !selection.isTree, !selection.isPin, selection.plantID == nil { clearSelection() }
            }
            if layers.trees != oldValue.trees, selection?.isTree == true { clearSelection() }
            // pins hidden: not tappable, so no pin card stays open (nor a move)
            if layers.pins != oldValue.pins, !layers.pins {
                movingPin = nil
                if selection?.isPin == true { clearSelection() }
            }
            if layers.plants != oldValue.plants, !layers.plants, selection?.plantID != nil { clearSelection() }
        }
    }

    /// A key row tapped in the legend: its community's polygons get the
    /// dashed "same community" line. Cleared by a selection, an overlay
    /// change, a tap on an empty spot of the map, Escape, or a second tap on
    /// the same row (`toggleKeyHighlight`).
    var keyHighlight: String? {
        // clearing the highlight (Escape, a second key-row tap, an overlay
        // change) leaves "Show on map" the way it came
        didSet { if let spotlight, keyHighlight != spotlight.code { exitSpotlight() } }
    }

    /// "Show on map": one community soloed statewide or patch by patch
    /// (Map/Spotlight.swift). Its exit pill sits on the map.
    var spotlight: Spotlight?
    /// Set when the spotlight goes: whether the camera flies back to where
    /// it was (an exit) or stays (she tapped the map and is exploring).
    @ObservationIgnored var spotlightRestoresCamera = false

    /// A key row's tap: highlight that community, or clear it when it is
    /// already the highlighted one. Returns whether it is now highlighted.
    @discardableResult
    func toggleKeyHighlight(_ code: String) -> Bool {
        keyHighlight = keyHighlight == code ? nil : code
        return keyHighlight != nil
    }

    /// The style for the current layers, as the map should load it (live
    /// LIST sources only while there is a network path).
    func styleJSON(selection style: SelectionStyle) -> String {
        StyleBuilder.json(state: layers, data: data, tables: tables, selection: style,
                          online: Connectivity.shared.online, areas: shared.areas.styleSources)
    }

    /// The selection as the style draws it (feature id from the map tap).
    func selectionStyle(featureID: UInt64?) -> SelectionStyle {
        SelectionStyle(featureID: selection == nil ? nil : featureID,
                       community: selection?.communityCode ?? keyHighlight)
    }

    // MARK: Map

    /// Requested user tracking; the map writes back when a pan ends it.
    var trackingMode: TrackingMode = .off
    var selection: FeatureSelection? {
        // a new tap or a close drops the whole stack
        didSet {
            if selection?.id != oldValue?.id {
                cardPath = []
                pinProjectForm = false
                // anything else on the map: a pin waiting for its fix is off
                cancelPendingPin()
            }
            // closing the card or selecting something else ends a move
            if let moving = movingPin, selection?.pinID != moving { movingPin = nil }
            if selection != nil { movingPlant = nil }
        }
    }
    /// Views pushed over the card (group list, plant sheet), oldest first.
    var cardPath: [CardRoute] = [] {
        // the plant sheet that showed the photo viewer is gone
        didSet {
            if cardPath != oldValue { photoViewer = nil }
            if !cardPath.isEmpty { cancelPendingPin() }
        }
    }

    /// Pushes a view over the card — never the same one twice in a row (a
    /// double tap lands on the row again before the push shows).
    func push(_ route: CardRoute) {
        guard selection != nil, cardPath.last != route else { return }
        cardPath.append(route)
    }

    var authorization: CLAuthorizationStatus = .notDetermined

    // MARK: Panel and modals

    /// Place search: query, results, the picked place's pin (Search/).
    let search = SearchModel()
    /// The modal on screen (at most one).
    var modal: ModalRequest? {
        didSet {
            if modal != oldValue { modalDepth = 0; photoViewer = nil }
            if modal != nil { cancelPendingPin() }
        }
    }
    /// A plant sheet's photos full screen: the sheet that opened it
    /// (`PhotoViewer`; each plant sheet presents only its own).
    var photoViewer: UUID? {
        didSet { if photoViewer != nil { cancelPendingPin() } }
    }
    /// Levels pushed inside the open modal's own navigation (Layers ▸ Key /
    /// Storage, Identify ▸ plant sheet, Credits ▸ Acknowledgements): the
    /// modal reports it (`ModalEscape`), so Escape pops one level before it
    /// closes the modal.
    var modalDepth = 0
    /// Bumped by Escape while `modalDepth > 0`: the modal pops one level.
    private(set) var modalPopRequest = 0
    /// Set by RootView from the size classes.
    private(set) var panelLayout: PanelLayout = .sheet {
        didSet { if panelLayout != oldValue { photoViewer = nil } }
    }

    // MARK: First launch

    /// The one-time welcome over the map (App/FirstLaunch.swift): until she
    /// taps OK, opens Layers or Identify, or taps a feature.
    private(set) var showsWelcome: Bool
    @ObservationIgnored private let welcome: WelcomeStore

    func dismissWelcome() {
        guard showsWelcome else { return }
        showsWelcome = false
        welcome.markSeen()
    }

    // MARK: Location messages

    private(set) var notice: LocationNotice?
    /// Tracking asked for while the permission prompt is up; it starts once
    /// the answer is yes (the map drops tracking until then).
    @ObservationIgnored private var trackingAwaitingPermission: TrackingMode?
    @ObservationIgnored private var noFixShown = false
    @ObservationIgnored private var lastFix: ContinuousClock.Instant?
    /// The last position MapLibre reported (pins at the current location).
    @ObservationIgnored private(set) var lastLocation: CLLocation?
    @ObservationIgnored private var noFixWatch: Task<Void, Never>?
    @ObservationIgnored private var noticeTimer: Task<Void, Never>?
    /// How long following may go without a position before saying so.
    static let noFixDelay: Duration = .seconds(10)
    /// A fix older than this no longer counts as "the map shows where you are".
    static let fixStaleAfter: Duration = .seconds(60)
    /// How long a location message stays up.
    static let noticeDuration: Duration = .seconds(10)

    init(shared: AppData, layers: LayerState = .default, clock: LocationClock = .live, welcome: WelcomeStore = WelcomeStore()) {
        self.shared = shared
        self.layers = layers
        self.clock = clock
        self.welcome = welcome
        showsWelcome = !welcome.seen
        search.near = { [map] in map.centre.map { GeoPoint(longitude: $0.longitude, latitude: $0.latitude) } }
        // a picked place is a new view: the card and a soloed community go
        search.onPick = { [weak self] in
            self?.endSpotlight()
            self?.clearSelection()
        }
        // a search begun: a pin waiting for its fix is off
        search.onBegin = { [weak self] in self?.cancelPendingPin() }
    }

    convenience init(data: DataLocation, tables: MapTables, layers: LayerState = .default, clock: LocationClock = .live,
                     welcome: WelcomeStore = WelcomeStore()) {
        self.init(shared: AppData(location: data, tables: tables), layers: layers, clock: clock, welcome: welcome)
    }

    // MARK: Selection

    func select(_ feature: SelectedFeature) {
        // she found the core gesture: the welcome has done its job
        dismissWelcome()
        endSpotlight()
        // a map tap while the results are up (iPad, the phone's medium
        // detent) shows its card
        if search.isActive { search.end() }
        keyHighlight = nil
        selection = FeatureSelection(feature: feature)
    }

    /// A TASVEG polygon: names from the table (the tile's VEGCODE_D is the
    /// fallback for a code the table lacks), facts from the tile.
    func selectCommunity(code: String, sourceName: String?, attributes: [String: String] = [:],
                         at coordinate: CLLocationCoordinate2D? = nil) {
        let community = communities[code]
        let name = community?.name ?? sourceName ?? code
        func fact(_ key: String) -> String? {
            guard let v = attributes[key]?.trimmingCharacters(in: .whitespaces), !v.isEmpty, v != "null" else { return nil }
            return v
        }
        select(.community(CommunitySelection(
            code: code,
            name: Community.stripCodePrefix(name),
            colorHex: community?.color,
            group: community?.group ?? fact("VEG_GROUP"),
            structure: fact("FOREST_STR"),
            notableTrees: fact("NOTABLE_TD"),
            weeds: fact("WEED_TYP_D"),
            latitude: coordinate?.latitude,
            longitude: coordinate?.longitude
        )))
    }

    func clearSelection() {
        selection = nil
    }

    // MARK: Modals and Escape

    func present(_ presentation: Presentation) {
        // the Pins screen exists only while pins are switched on, and never
        // over a sheet of the card's own (its project editor), the reader or
        // a photo: UIKit would refuse it, leaving `modal` set with nothing up
        if presentation == .pins, !canPresentPins { return }
        if presentation == .plantLog, plantLog == nil || !canPresentPins { return }
        // the iPad's Layers popover goes first; its sheet follows once the
        // popover has gone (`layersDidDisappear`) — presenting the root's
        // sheet while the popover is still dismissing can be refused
        if let current = modal, current.layout == .card, current.presentation == .layers, presentation != .layers {
            pendingPresentation = presentation
            modal = nil
            return
        }
        pendingPresentation = nil
        if presentation == .layers || presentation == .plantID { dismissWelcome() }
        if presentation == .plantID, modal?.presentation != .plantID { PlantIDOpenTiming.begin() }
        modal = ModalRequest(presentation: presentation, layout: panelLayout)
    }

    /// Pins can open now (⌘P, the chip, Layers): switched on, and nothing
    /// on screen that a sheet can't go over.
    var canPresentPins: Bool {
        pins != nil && !pinProjectForm && !documents.isReading && photoViewer == nil && !pinsScreenShown
    }

    /// A modal asked for while the Layers popover was up (iPad).
    @ObservationIgnored private var pendingPresentation: Presentation?

    /// The Layers popover has gone: the modal asked for from it shows now.
    func layersDidDisappear() {
        guard let next = pendingPresentation else { return }
        pendingPresentation = nil
        present(next)
    }

    func dismissModal() { modal = nil }

    /// The sheet ↔ card layout changed. A modal belongs to the container that
    /// hosted it, which is gone: reset (the user reopens it in the new layout).
    func layoutChanged(to layout: PanelLayout) {
        guard layout != panelLayout else { return }
        panelLayout = layout
        modal = nil
        pendingPresentation = nil
    }

    /// Whether `presentation` is up in `layout` (hosts ask this).
    func isPresenting(_ presentation: Presentation, in layout: PanelLayout) -> Bool {
        modal?.presentation == presentation && modal?.layout == layout
    }

    /// The next thing Escape closes, nil when there is nothing to close.
    var escapeStep: EscapeStep? {
        if documents.isReading { return .closeDocument }
        if photoViewer != nil { return .closePhoto }
        if let modal { return modalDepth > 0 ? .modalBack : .dismiss(modal.presentation) }
        if isFraming { return .cancelFraming }
        if isMovingMark { return .cancelPinMove }
        if search.fieldFocused { return .leaveSearchField }
        if search.isActive { return .closeSearch }
        if selection?.isPin == true, pinProjectForm { return .closeProjectForm }
        if selection != nil, !cardPath.isEmpty { return .back }
        if selection != nil { return .closeCard }
        if keyHighlight != nil { return .clearHighlight }
        if search.pin != nil { return .clearSearchPin }
        return nil
    }

    /// Escape: back one level.
    func escape() {
        switch escapeStep {
        case .closeDocument: documents.closeReader()
        case .closePhoto: photoViewer = nil
        case .modalBack: modalPopRequest += 1
        case .dismiss: modal = nil
        case .cancelFraming: cancelFraming()
        case .cancelPinMove: cancelPinMove()
        // typed in it: the form asks first, as its ✕ does
        case .closeProjectForm: if pinProjectFormEdited { pinProjectFormEscape += 1 } else { pinProjectForm = false }
        case .back: cardPath.removeLast()
        case .closeCard: clearSelection()
        case .clearHighlight: keyHighlight = nil
        case .leaveSearchField: search.fieldFocused = false
        case .closeSearch: search.end()
        case .clearSearchPin: search.clearPin()
        case nil: break
        }
    }

    // MARK: Detailed areas

    /// Framing an area on the map: a dashed frame over the uncovered map and
    /// a glass bar with the live size (AreaFraming.swift). Taps on the map
    /// don't select anything meanwhile.
    private(set) var isFraming = false
    /// The framed box handed to the setup sheet by Next.
    private(set) var areaDraft: AreaBox?
    /// Layers opens with Storage pushed (after Download: the new row; the
    /// "Maps arriving" chip: the maps), scrolled to `storageOpenTarget`.
    var opensStorage = false
    @ObservationIgnored var storageOpenTarget: String?

    /// Storage over the map, from anywhere (the chip, Download).
    func openStorage(at target: String?) {
        storageOpenTarget = target
        opensStorage = true
        present(.layers)
    }
    /// "Show on map" for a detailed area: the map frames it (each request
    /// a new serial, so the same area can be asked for twice).
    private(set) var areaFocus: AreaFocus?

    nonisolated struct AreaFocus: Equatable, Sendable {
        let box: AreaBox
        let serial: Int
    }

    func showArea(_ box: AreaBox) {
        modal = nil
        if isFraming { cancelFraming() }
        if trackingMode != .off { trackingMode = .off }
        areaFocus = AreaFocus(box: box, serial: (areaFocus?.serial ?? 0) + 1)
    }

    /// "Download an area…" (Storage, Layers): the modal goes, the map frames.
    func startFraming() {
        cancelPendingPin()
        modal = nil
        movingPin = nil
        movingPlant = nil
        endSpotlight()
        if search.isActive { search.end() }
        clearSelection()
        keyHighlight = nil
        areaDraft = nil
        // the frame is the box that downloads: north up, the map still
        // (following would drag it away; the map turns north as it opens)
        if trackingMode != .off { trackingMode = .off }
        isFraming = true
    }

    func cancelFraming() {
        isFraming = false
        areaDraft = nil
        map.framedBox = nil
        map.draftRect = nil
        if modal?.presentation == .areaSetup { modal = nil }
    }

    /// Next: the setup sheet for the box in the frame (if it fits).
    func framingNext() {
        guard isFraming, let box = map.framedBox, AreaPlan.fitsFraming(box) else { return }
        areaDraft = box
        present(.areaSetup)
    }

    /// Download tapped: framing ends and Storage shows the new row.
    func areaStarted() {
        isFraming = false
        areaDraft = nil
        map.framedBox = nil
        map.draftRect = nil
        openStorage(at: StorageTarget.areas)
    }

    // MARK: Pins (Pins/AppModel+Pins.swift)

    /// nil while pins are switched off (`Features.pins`).
    var pins: PinStore? { shared.pins }
    /// Moving this pin: the next map tap is its new spot (a bar says so).
    var movingPin: UUID? {
        didSet { if movingPin != nil { cancelPendingPin() } }
    }
    /// Setting where this logged plant grew: the next map tap (PlantLog/).
    var movingPlant: UUID? {
        didSet { if movingPlant != nil { cancelPendingPin() } }
    }
    /// The log's "What is it?" picker is up (Escape closes it first).
    var plantNaming = false
    /// The plant the log opens at (a card's "Open in plant log").
    @ObservationIgnored var plantLogTarget: UUID?
    /// A new pin's card opens with its title field focused (long-press).
    var pinTitleFocus: UUID?
    /// Bumped when a pin is placed (the light haptic's trigger).
    private(set) var pinPlacedCount = 0
    /// The pin whose card's title or note field has the keyboard (the
    /// phone's sheet goes to its large detent meanwhile). An id, so the card
    /// that goes away clears only its own state, never the next card's.
    var pinEditing: UUID?
    /// The "pins couldn't be opened" notice was put away (this session).
    var pinStoreNoticeDismissed = false
    /// The card's "New project…" form is open (Escape closes just that).
    var pinProjectForm = false {
        didSet { if pinProjectForm { cancelPendingPin() } }
    }
    /// The pin card's camera or photo library is up (PinPhotos).
    var pinPhotoSourceShown = false {
        didSet { if pinPhotoSourceShown { cancelPendingPin() } }
    }
    /// Something is typed in that form: Escape asks it (`pinProjectFormEscape`)
    /// rather than closing it.
    @ObservationIgnored var pinProjectFormEdited = false
    /// Bumped by Escape while the form has something typed.
    private(set) var pinProjectFormEscape = 0
    /// The Pins screen is up — as the modal, or over Layers or Storage on
    /// an iPad: the map's Undo pill stays down (the screen shows its own)
    /// and ⌘P has nothing to open.
    var pinsScreenShown = false {
        didSet { if pinsScreenShown { cancelPendingPin() } }
    }
    /// The camera eases to a pin placed out of sight (the pin button).
    private(set) var pinFocus: PinFocus?
    /// "Show on map" and a pin picked in the Pins screen: the camera frames
    /// them once the screen has gone (`PinsFit`).
    var pinsFit: PinsFit?
    /// The freshest position Core Location has (MapLibre 7.0.0 drops a
    /// sample at an unchanged coordinate, so standing still its last
    /// report grows old while the system keeps a fresh one).
    @ObservationIgnored var systemLocation: @MainActor () -> CLLocation? = { SystemLocation.latest }
    /// Wall-clock time, to judge a fix's age by its timestamp.
    @ObservationIgnored var wallClock: @MainActor () -> Date = { Date() }
    /// The pin button found no fix yet and said "Waiting for a location
    /// fix": the pin is placed at the first FRESH fix (`PendingPin`) — as
    /// long as that notice is up and she does nothing else meanwhile
    /// (`cancelPendingPin`).
    @ObservationIgnored var pendingPin: PendingPin? {
        didSet { if (pendingPin == nil) != (oldValue == nil) { watchFreshFixes(pendingPin != nil) } }
    }
    /// While the pin button waits: Core Location's own updates, besides
    /// MapLibre's (which drops a sample at an unchanged coordinate — after
    /// the permission prompt the cached sample comes first, then fresh ones
    /// at the same spot that MapLibre never passes on; Wi-Fi positioning
    /// repeats coordinates too). Off in unit tests.
    @ObservationIgnored var watchesFreshFixes = true
    @ObservationIgnored private var freshFixes: Task<Void, Never>?
    /// The window is in the background (the scene phase): a fix arriving
    /// then places nothing.
    @ObservationIgnored var sceneInBackground = false
    /// A pin just deleted: the Undo banner.
    private(set) var pinUndo: PinUndo?
    @ObservationIgnored var pinUndoTimer: Task<Void, Never>?
    /// Bumped to ask for the user's location (the pin button before
    /// location was ever allowed: the map turns its dot on, iOS asks).
    private(set) var locationRequest = 0
    /// How long the Undo banner stays up (UI tests on a slow runner:
    /// `-pinUndoSeconds S`, DEBUG only).
    static let pinUndoDuration: Duration = {
        #if DEBUG
        let s = UserDefaults.standard.double(forKey: "pinUndoSeconds")
        if s > 0 { return .milliseconds(Int(s * 1000)) }
        #endif
        return .seconds(8)
    }()
    /// How long the pin button's wait may outlast its notice while iOS's
    /// permission prompt is still unanswered (seconds after the press).
    static let pinPromptPatience: TimeInterval = 60
    /// A fix less accurate than this is no place for a pin.
    nonisolated static let pinMaxAccuracy: Double = 500

    nonisolated struct PinFocus: Equatable, Sendable {
        let latitude: Double
        let longitude: Double
        let serial: Int
    }

    func focusPin(latitude: Double, longitude: Double) {
        pinFocus = PinFocus(latitude: latitude, longitude: longitude, serial: (pinFocus?.serial ?? 0) + 1)
    }

    /// Core Location's live updates while the pin button waits (only the
    /// ones taken after the press count: `PendingPin`).
    private func watchFreshFixes(_ on: Bool) {
        freshFixes?.cancel()
        freshFixes = nil
        guard on, watchesFreshFixes else { return }
        freshFixes = Task { [weak self] in
            do {
                for try await update in CLLocationUpdate.liveUpdates() {
                    guard !Task.isCancelled, let self else { return }
                    if let location = update.location { self.fixArrived(location) }
                }
            } catch {}
        }
    }

    /// Bumped after a move and after Undo of a move: the map brings the
    /// selected pin into the area she can see, clear of the "Pin moved"
    /// pill too (`MapCoordinator.apply(pinReveal:)`).
    private(set) var pinRevealRequest = 0

    func revealMovedPin() { pinRevealRequest += 1 }

    /// What the Undo banner brings back: a pin, or a project with the pins
    /// that went with it — or a moved pin's old spot (`movedFrom`).
    nonisolated struct PinUndo: Equatable, Sendable {
        let pin: UUID?
        var project: UUID? = nil
        /// The pin's or the project's name.
        let title: String
        /// A project's pins that went with it.
        var pinCount = 0
        /// A move, not a delete: where the pin was, and how it was placed.
        var movedFrom: PinSpot? = nil
        /// A logged plant's place set or moved: what it was (PlantLog/).
        var plant: PlantSpot? = nil
        let serial: Int
    }

    /// A logged plant's place as it was before a tap changed it.
    nonisolated struct PlantSpot: Equatable, Sendable {
        let plant: UUID
        let latitude: Double?
        let longitude: Double?
        let accuracy: Double?
        /// `LoggedPlant.Placement` raw value.
        let placedBy: String
        let place: String
        let area: String
    }

    /// A pin's position as placed (what Undo of a move puts back).
    nonisolated struct PinSpot: Equatable, Sendable {
        let latitude: Double
        let longitude: Double
        /// `SavedPin.Placement` raw value.
        let placedBy: String
        let accuracy: Double?
        let altitude: Double?
    }

    func pinPlaced() { pinPlacedCount += 1 }
    func requestLocation() { locationRequest += 1 }

    func setPinUndo(_ undo: PinUndo?) {
        pinUndoTimer?.cancel()
        pinUndo = undo
        guard let undo else { return }
        pinUndoTimer = Task { [weak self, clock] in
            do { try await clock.sleep(Self.pinUndoDuration) } catch { return }
            guard !Task.isCancelled, let self, self.pinUndo == undo else { return }
            self.pinUndo = nil
        }
    }

    /// The freshest fix at hand — Core Location's own latest or the last one
    /// MapLibre reported — when it is recent (taken less than
    /// `fixStaleAfter` ago, by its timestamp) and accurate enough to put a
    /// pin on (`pinMaxAccuracy`).
    var usableFix: CLLocation? {
        let now = wallClock()
        return [systemLocation(), lastLocation].compactMap { $0 }
            .filter { fix in
                fix.horizontalAccuracy >= 0 && fix.horizontalAccuracy <= Self.pinMaxAccuracy
                    && now.timeIntervalSince(fix.timestamp) < Double(Self.fixStaleAfter.components.seconds)
            }
            .max { $0.timestamp < $1.timestamp }
    }


    // MARK: Location

    var isLocationDenied: Bool { authorization == .denied || authorization == .restricted }

    /// Location button: off → follow → follow with heading → off.
    func cycleTracking() {
        if isLocationDenied {
            trackingMode = .off
            show(.denied)
            return
        }
        let wasOff = trackingMode == .off
        trackingMode = trackingMode.next
        trackingAwaitingPermission = authorization == .notDetermined && trackingMode != .off ? trackingMode : nil
        if trackingMode == .off {
            noFixWatch?.cancel()
        } else if wasOff {
            watchForFix()
        }
    }

    /// The map changed tracking itself (a pan ends following).
    func mapChangedTracking(to mode: TrackingMode) {
        guard mode != trackingMode else { return }
        if mode == .off, authorization != .notDetermined { trackingAwaitingPermission = nil }
        trackingMode = mode
        if mode == .off { noFixWatch?.cancel() }
    }

    func locationUpdated(_ location: CLLocation? = nil) {
        lastFix = clock.now()
        if let location { lastLocation = location }
        noFixWatch?.cancel()
        // the pin button waiting: a fresh fix places its pin; a stale or
        // coarse one changes nothing (the notice and the wait stay)
        if pendingPin != nil {
            fixArrived(location)
            return
        }
        if notice == .noFix || notice == .waitingForPin { dismissNotice() }
        // "Move to my location" said there was none: there is one now
        if notice == .noFixForMove, usableFix != nil { dismissNotice() }
    }

    /// MapLibre reported a location failure. MapLibre Native 7.0.0 forwards
    /// only `kCLErrorDenied` (`MLNMapView.mm`, locationManager:didFailWithError:)
    /// and has already switched tracking and the puck off; a temporary "no
    /// fix" never reaches us — `watchForFix` covers that.
    func locationDenied() {
        authorization = .denied
        trackingMode = .off
        noFixWatch?.cancel()
        show(.denied)
    }

    func authorizationChanged(to status: CLAuthorizationStatus) {
        authorization = status
        let pending = trackingAwaitingPermission
        if status != .notDetermined { trackingAwaitingPermission = nil }
        if isLocationDenied {
            if trackingMode != .off || pending != nil {
                trackingMode = .off
                noFixWatch?.cancel()
                show(.denied)
            }
        } else if status != .notDetermined, let pending, trackingMode == .off {
            trackingMode = pending
            watchForFix()
        }
        pinButtonAnswered(status)
    }

    func dismissNotice() {
        noticeTimer?.cancel()
        notice = nil
        pendingPin = nil
    }

    /// Following started: if no position arrives within `noFixDelay`, say so
    /// once — unless the map still shows a recent fix (the puck from before
    /// following, younger than `fixStaleAfter`); then check again when that
    /// fix goes stale. Any new fix ends the watch.
    private func watchForFix() {
        noFixWatch?.cancel()
        noFixWatch = Task { [weak self, clock] in
            var wait = Self.noFixDelay
            while true {
                do { try await clock.sleep(wait) } catch { return }
                guard !Task.isCancelled, let self, self.trackingMode != .off else { return }
                if let lastFix = self.lastFix {
                    let age = lastFix.duration(to: clock.now())
                    if age < Self.fixStaleAfter {
                        wait = Self.fixStaleAfter - age
                        continue
                    }
                }
                self.showNoFixOnce()
                return
            }
        }
    }

    /// One "no fix" message per session.
    private func showNoFixOnce() {
        guard !noFixShown else { return }
        noFixShown = true
        show(.noFix)
    }

    #if DEBUG
    /// Screenshots: `-debugNotice denied|noFix` shows that message at launch.
    func debugShowNotice() {
        switch UserDefaults.standard.string(forKey: "debugNotice") {
        case "denied": show(.denied)
        case "noFix": show(.noFix)
        default: break
        }
    }
    #endif

    /// Shows a location message for `noticeDuration`. It replaces any
    /// other — and with it a pin waiting for its fix (the waiting notice
    /// is that request's only sign).
    func show(_ notice: LocationNotice) {
        pendingPin = nil
        self.notice = notice
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self, clock] in
            do { try await clock.sleep(Self.noticeDuration) } catch { return }
            guard !Task.isCancelled, let self else { return }
            if let pending = self.pendingPin, self.notice == .waitingForPin {
                // iOS's permission prompt still up: reading it must not use
                // up the wait (for up to a minute after the press)
                if self.authorization == .notDetermined,
                   self.wallClock().timeIntervalSince(pending.pressedAt) < Self.pinPromptPatience {
                    self.show(.waitingForPin)
                    self.pendingPin = pending
                    return
                }
                // the wait ran out without a fresh fix: say so, honestly
                self.show(.noFixForPin)
                return
            }
            self.notice = nil
        }
    }
}
