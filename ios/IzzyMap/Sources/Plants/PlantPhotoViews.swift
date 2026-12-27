import IzzyKit
import SwiftUI

/// A square thumbnail, photo aspect-filled (data is square: no radius):
/// the guide's photo, else — the guide has none, or offline with none of
/// its photos stored — the plant-ID reference photo, exactly when the plant
/// sheet shows it with its credit (`PlantSheet.standIn`); the growth-form
/// pictogram until a photo arrives, and for good when there is neither.
struct PlantThumb: View {
    let plant: Plant
    let side: CGFloat
    /// false where the credit beside it is the guide's (Identify's lists,
    /// which show a reference photo by their own rule).
    var allowsStandIn = true
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    /// The plant `image` shows.
    @State private var loaded: Int?
    /// `image` is the reference photo in the place of the guide's: replaced
    /// as soon as the guide's can be had.
    @State private var standsIn = false

    private var pixels: Int { Int(side * scale) }

    var body: some View {
        ZStack {
            FormPlaceholder(shape: plant.silhouette)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .clipped()
                    .transition(.opacity)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .overlay { Rectangle().strokeBorder(DesignColor.keyline.opacity(0.5), lineWidth: 0.5) }
        .accessibilityHidden(true)
        .task(id: PhotoLoad(id: plant.id, online: Connectivity.shared.online, refs: PlantIDRefPhotos.shared.revision)) {
            if image != nil, loaded == plant.id, !standsIn { return }
            if loaded != plant.id || standsIn { image = nil; standsIn = false }
            loaded = plant.id
            if let photo = plant.photos.first {
                if let hit = PlantPhotoStore.shared.cached(photo, size: .thumb, pixels: pixels) {
                    image = hit
                    return
                }
                let fetched = await PlantPhotoStore.shared.image(photo, size: .thumb, pixels: pixels)
                guard !Task.isCancelled else { return }
                if let fetched {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { image = fetched }
                    return
                }
                // online the sheet may still get it: no stand-in then
                guard allowsStandIn, PlantSheet.refStandsIn(
                    guidePhotos: plant.photos.count,
                    stored: plant.photos.contains { PlantPhotoStore.shared.isStored($0) },
                    reachable: Connectivity.shared.online) else { return }
            }
            guard let ref = PlantIDRefPhotos.shared.photo(forPlant: plant) else { return }
            await RefPhotoLoad.run(ref, pixels: pixels) { img in
                guard let img else { return }
                standsIn = !plant.photos.isEmpty
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { image = img }
            }
        }
    }
}

/// One photo on the plant sheet's plate: a fixed 4:3 box (the large
/// file's pixel size is unknown), the photo contained in it on the sheet's
/// own ground (no pillarbox colour: the photo's square edges carry the
/// plate), nothing written on the photo.
struct PlantPhotoPlate: View {
    let photo: PlantPhoto
    let shape: PlantSilhouette
    let width: CGFloat
    /// It couldn't be had (offline, or the fetch failed); true: the guide
    /// answered that it isn't there.
    var onMissing: (Bool) -> Void = { _ in }
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var settled = false
    /// The photo `image` shows.
    @State private var loaded: PlantPhoto?

    var body: some View {
        ZStack {
            Color.clear
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else {
                VStack(spacing: 8) {
                    GrowthFormGlyph(shape: shape, ink: DesignColor.secondaryInk.opacity(0.6))
                        .frame(width: width * 0.22, height: width * 0.22)
                    if settled {
                        // the states' one icon language (App/FirstLaunch.swift)
                        let offline = !Connectivity.shared.online
                        Label {
                            Text(offline
                                 ? "You’re offline, and this photo isn’t on your \(DeviceNoun.current) yet. To see photos offline, download all plant photos in Storage."
                                 : "This photo couldn’t be loaded. Try again later.")
                        } icon: {
                            Image(systemName: offline ? StateSymbol.offline : StateSymbol.failed)
                        }
                        .font(.footnote)
                        .foregroundStyle(DesignColor.secondaryInk)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .accessibilityIdentifier("photo-state")
                    }
                }
            }
        }
        .frame(width: width, height: width * 3 / 4)
        .clipped()
        .task(id: PhotoLoad(id: photo.storedName.hashValue, online: Connectivity.shared.online)) {
            if image != nil, loaded == photo { return }
            if loaded != photo { image = nil; settled = false }
            loaded = photo
            let pixels = Int(width * scale)
            if let hit = PlantPhotoStore.shared.cached(photo, size: .large, pixels: pixels) {
                image = hit
                return
            }
            let fetched = await PlantPhotoStore.shared.image(photo, size: .large, pixels: pixels)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                image = fetched
                settled = true
            }
            if fetched == nil {
                let gone = await PlantPhotoStore.shared.isRefused(photo)
                guard !Task.isCancelled else { return }
                onMissing(gone)
            }
        }
    }
}

/// A photo view's load key: the photo and the network state, so a photo
/// that couldn't be had offline (or behind a captive portal) is asked for
/// again when the connection comes back.
nonisolated struct PhotoLoad: Hashable, Sendable {
    var id: Int
    var online: Bool
    /// The reference photos' index revision (a stand-in may now exist).
    var refs = 0
}

/// The plant sheet's plate for a plant whose guide profile has no photo:
/// the plant-ID reference photo in the same 4:3 box, contained; what it
/// shows when it isn't a field photo ("Herbarium specimen") and its full
/// credit go under it (PlantSheet).
struct RefPhotoPlate: View {
    let photo: PlantIDRefPhoto
    let shape: PlantSilhouette
    let width: CGFloat
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var failed = false
    /// The request `image` belongs to (a re-appear doesn't fade it in again).
    @State private var loaded: PhotoRequestKey?

    var body: some View {
        ZStack {
            Color.clear
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else {
                VStack(spacing: 8) {
                    GrowthFormGlyph(shape: shape, ink: DesignColor.secondaryInk.opacity(0.6))
                        .frame(width: width * 0.22, height: width * 0.22)
                    if failed {
                        Label("Couldn’t show the photo.", systemImage: StateSymbol.failed)
                            .font(.footnote)
                            .foregroundStyle(DesignColor.secondaryInk)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                            .accessibilityIdentifier("photo-state")
                    }
                }
            }
        }
        .frame(width: width, height: width * 3 / 4)
        .clipped()
        .task(id: PhotoRequestKey(file: photo.file, revision: PlantIDRefPhotos.shared.revision)) {
            let key = PhotoRequestKey(file: photo.file, revision: PlantIDRefPhotos.shared.revision)
            if image != nil, loaded == key { return }
            image = nil
            failed = false
            await RefPhotoLoad.run(photo, pixels: Int(width * scale)) { img in
                if img != nil { loaded = key }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    image = img
                    failed = img == nil
                }
            }
        }
    }
}

private struct PhotoRequestKey: Equatable {
    let file: String
    let revision: Int
}
