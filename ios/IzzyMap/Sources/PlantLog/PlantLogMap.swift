import CoreLocation
import IzzyKit
import MapLibre
import SwiftUI
import UIKit

/// Logged plants on the map (Izzy, 2026-12-26: a mark of their own): an ink
/// square with a white leaf. Pins are round and carry their project's
/// colour; a logged plant has tags, not a project, so it stays ink — no
/// new hue among the map's data colours. Runtime layers like the pins'
/// (`PinPresenter`), just below them.
final class PlantMarkPresenter {
    typealias L = StyleBuilder.LayerID
    private var applied: (revision: Int, visible: Bool, selected: UUID?)?
    private(set) var features: [MLNPointFeature] = []

    static let image = "plant-mark"
    static let selectedImage = "plant-mark-selected"
    /// The mark's side at z14 and closer, its white edge included.
    static let side: CGFloat = 24
    static let selectedSide: CGFloat = 36
    /// Its size by zoom, as the pins' discs grow.
    static let scale: [Any] = ["interpolate", ["exponential", 1.5], ["zoom"],
                               8, ["case", ["==", ["get", "sel"], true], 1, 0.42] as [Any],
                               11, ["case", ["==", ["get", "sel"], true], 1, 0.62] as [Any],
                               14, 1]

    func apply(_ store: PinStore, visible: Bool, selected: UUID?, to map: MLNMapView) {
        guard applied?.revision != store.revision || applied?.visible != visible || applied?.selected != selected else { return }
        applied = (store.revision, visible, selected)
        features = visible ? Self.features(store.mapPlants, selected: selected) : []
        if let source = map.style?.source(withIdentifier: StyleBuilder.SourceID.plants) as? MLNShapeSource {
            source.shape = MLNShapeCollectionFeature(shapes: features)
        } else {
            addLayers(map)
        }
    }

    /// A reloaded style starts without our layers.
    func styleLoaded(_ map: MLNMapView, store: PinStore, visible: Bool, selected: UUID?) {
        features = visible ? Self.features(store.mapPlants, selected: selected) : []
        applied = (store.revision, visible, selected)
        addLayers(map)
    }

    static func features(_ plants: [LoggedPlant], selected: UUID? = nil) -> [MLNPointFeature] {
        plants.compactMap { plant in
            guard let lat = plant.lat, let lon = plant.lon else { return nil }
            let f = MLNPointFeature()
            f.coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            let name = BotanicalNames.mapParts(plant.mapLabel ?? "")
            f.attributes = ["id": plant.id.uuidString, "label": name.whole, "taxon": name.taxon, "rank": name.rank, "epithet": name.epithet, "sel": plant.id == selected]
            return f
        }
    }

    private func addLayers(_ map: MLNMapView) {
        guard let style = map.style else { return }
        for id in L.plants { if let layer = style.layer(withIdentifier: id) { style.removeLayer(layer) } }
        if let old = style.source(withIdentifier: StyleBuilder.SourceID.plants) { style.removeSource(old) }
        let source = MLNShapeSource(identifier: StyleBuilder.SourceID.plants,
                                    shape: MLNShapeCollectionFeature(shapes: features), options: nil)
        style.addSource(source)
        style.setImage(Self.drawn(selected: false), forName: Self.image)
        style.setImage(Self.drawn(selected: true), forName: Self.selectedImage)

        // always drawn, and an obstacle for every label below it
        let mark = MLNSymbolStyleLayer(identifier: L.plantsMark, source: source)
        mark.iconImageName = NSExpression(mglJSONObject: ["case", ["==", ["get", "sel"], true], Self.selectedImage, Self.image] as [Any])
        mark.iconScale = NSExpression(mglJSONObject: Self.scale)
        mark.iconAllowsOverlap = NSExpression(forConstantValue: true)
        mark.iconIgnoresPlacement = NSExpression(forConstantValue: false)

        // the name in the pins' label style
        let label = MLNSymbolStyleLayer(identifier: L.plantsLabel, source: source)
        label.minimumZoomLevel = 14
        label.predicate = NSPredicate(format: "label != ''")
        // taxa in italics, "sp." and "subsp." upright (BotanicalNames' rule)
        label.text = NSExpression(mglJSONObject:
            ["format", ["get", "taxon"], ["text-font": ["literal", StyleBuilder.italicFont]],
             ["get", "rank"], ["text-font": ["literal", StyleBuilder.regularFont]],
             ["get", "epithet"], ["text-font": ["literal", StyleBuilder.italicFont]]] as [Any])
        label.textFontNames = NSExpression(forConstantValue: StyleBuilder.regularFont)
        label.textFontSize = NSExpression(forConstantValue: PinPresenter.labelSize)
        label.textColor = NSExpression(forConstantValue: PinPresenter.ink)
        label.textHaloColor = NSExpression(forConstantValue: UIColor(white: 1, alpha: 0.85))
        label.textHaloWidth = NSExpression(forConstantValue: 1.5)
        label.textVariableAnchor = NSExpression(forConstantValue: ["top", "bottom", "right", "left"])
        label.textRadialOffset = NSExpression(mglJSONObject:
            ["case", ["==", ["get", "sel"], true], (Double(Self.selectedSide) / 2 + 5) / PinPresenter.labelSize,
             (Double(Self.side) / 2 + 5) / PinPresenter.labelSize] as [Any])
        label.textJustification = NSExpression(forConstantValue: "auto")
        label.maximumTextWidth = NSExpression(forConstantValue: 9)

        // below her pins, above everything the map itself draws
        let anchor = style.layer(withIdentifier: L.pinsHalo) ?? style.layer(withIdentifier: L.selectionPoint)
        for layer in [label, mark] {
            if let anchor { style.insertLayer(layer, below: anchor) } else { style.addLayer(layer) }
        }
    }

    /// The mark: ink, a white leaf, a white edge and a hairline round it;
    /// selected, larger in the selection's red frame.
    static func drawn(selected: Bool) -> UIImage {
        let side = selected ? selectedSide : side
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            var r = CGRect(x: 0, y: 0, width: side, height: side)
            func fill(_ color: UIColor, inset: CGFloat) {
                r = r.insetBy(dx: inset, dy: inset)
                color.setFill()
                context.fill(r)
            }
            if selected { fill(PinColour.uiColor(hex: StyleBuilder.selectionRed), inset: 0) } else { fill(PinPresenter.ink, inset: 0) }
            fill(.white, inset: selected ? 3 : 0.75)
            fill(PinPresenter.ink, inset: 2)
            let glyph = UIImage(systemName: "leaf.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: r.width * 0.62, weight: .medium))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            if let glyph {
                glyph.draw(at: CGPoint(x: r.midX - glyph.size.width / 2, y: r.midY - glyph.size.height / 2))
            }
        }
    }

    /// The plant under a tap: the nearest mark in a fingertip box.
    static func hit(at point: CGPoint, in map: MLNMapView) -> UUID? {
        guard map.style?.layer(withIdentifier: L.plantsMark) != nil else { return nil }
        let r = PinPresenter.hitRadius
        let box = CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r)
        guard let nearest = MapCoordinator.nearest(map.visibleFeatures(in: box, styleLayerIdentifiers: [L.plantsMark]), to: point, in: map),
              let raw = nearest.attribute(forKey: "id") as? String else { return nil }
        return UUID(uuidString: raw)
    }
}

/// The map's mark in the interface (the card, the Layers tile, the bar).
struct PlantMark: View {
    var side: CGFloat = 22

    var body: some View {
        Image(systemName: "leaf.fill")
            .font(.system(size: side * 0.5, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(Color(uiColor: PinPresenter.ink))
            .padding(1.5)
            .background(.white)
            .overlay { Rectangle().strokeBorder(DesignColor.keyline, lineWidth: 0.5) }
            .accessibilityHidden(true)
    }
}

/// A tapped plant on the map: what it is, when and where, and the way to
/// its page in the log.
struct PlantLogCard: View {
    let model: AppModel
    let store: PinStore
    let plantID: UUID
    @Environment(\.panelActions) private var actions

    var body: some View {
        if let plant = store.plant(plantID) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    Button { model.openPlantLog(plantID) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            PlantLogThumb(store: store, plant: plant, side: 76)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(plant.typesetName)
                                    .font(.title3.weight(.semibold))
                                    .fontDesign(.serif)
                                    .foregroundStyle(DesignColor.ink)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let common = plant.commonHeadline {
                                    Text(common).font(.subheadline).foregroundStyle(DesignColor.ink)
                                }
                                Text([PlantLogText.day(plant.takenAt), PlantLogText.place(plant)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.subheadline)
                                    .foregroundStyle(DesignColor.secondaryInk)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("plant-card-open")
                    Spacer(minLength: 0)
                    CloseButton { model.clearSelection() }
                }
                HStack(spacing: 8) {
                    GetButton(title: "Open in plant log") { model.openPlantLog(plantID) }
                    GetButton(title: "Move") { model.startPlacingPlant(plantID) }
                        .accessibilityIdentifier("plant-card-move")
                }
                // the bottom of the glance: the whole card
                Color.clear.frame(height: 0)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(PanelContent.space)).minY } action: {
                        actions.peek($0)
                    }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("plant-card")
        }
    }
}

// MARK: - The window's side of it

extension AppModel {
    /// The plant log's store; nil while the log (or pins) is switched off.
    var plantLog: PinStore? { Features.plantLog ? pins : nil }

    /// What is picked on the map among her own things — a pin or a logged
    /// plant — and where: what the map keeps in sight.
    var selectedMark: (id: UUID, latitude: Double, longitude: Double)? {
        if let id = selection?.pinID, let pin = pins?.pin(id), pin.isOnMap { return (id, pin.lat, pin.lon) }
        if let id = selection?.plantID, let plant = plantLog?.plant(id), let lat = plant.lat, let lon = plant.lon { return (id, lat, lon) }
        return nil
    }

    func showPlantsLayer() {
        if !layers.plants { layers.plants = true }
    }

    /// A plant's card, its mark drawn.
    func selectPlant(_ id: UUID) {
        movingPin = nil
        showPlantsLayer()
        select(.plant(id))
    }

    /// The log at this plant's page.
    func openPlantLog(_ id: UUID?) {
        plantLogTarget = id
        present(.plantLog)
    }

    /// "Show on map": whatever sheet is up goes, the camera brings it into view.
    func showPlant(_ id: UUID) {
        guard let plant = plantLog?.plant(id), let lat = plant.lat, let lon = plant.lon else { return }
        leaveForMap()
        selectPlant(id)
        pinsFit = PinsFit(target: .pin(latitude: lat, longitude: lon), serial: (pinsFit?.serial ?? 0) + 1)
    }

    /// "Set on the map" / "Move": the next map tap is where it grew.
    func startPlacingPlant(_ id: UUID) {
        guard let plant = plantLog?.plant(id) else { return }
        leaveForMap()
        if let lat = plant.lat, let lon = plant.lon, plant.isInTasmania {
            showPlantsLayer()
            pinsFit = PinsFit(target: .pin(latitude: lat, longitude: lon), serial: (pinsFit?.serial ?? 0) + 1)
        }
        clearSelection()
        movingPlant = id
    }

    func placePlant(at coordinate: CLLocationCoordinate2D) {
        guard let id = movingPlant else { return }
        movingPlant = nil
        guard let log = plantLog, let plant = log.plant(id) else { return }
        // a slip of the finger must not cost a GPS position: Undo, as for pins
        let before = PlantSpot(plant: id, latitude: plant.lat, longitude: plant.lon, accuracy: plant.accuracy,
                               placedBy: plant.placedBy, place: plant.place, area: plant.area)
        setPinUndo(PinUndo(pin: nil, title: plant.displayName, plant: before, serial: (pinUndo?.serial ?? 0) + 1))
        log.placePlant(id, latitude: coordinate.latitude, longitude: coordinate.longitude)
        pinPlaced()
        selectPlant(id)
    }

    /// The next map tap has a job: a pin's or a plant's new spot.
    var movingMark: UUID? { movingPin ?? movingPlant }
    var isMovingMark: Bool { movingMark != nil }
}
