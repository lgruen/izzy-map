/// A short, honest message about location, shown as a banner.
nonisolated enum LocationNotice: Equatable, Sendable {
    /// Location access is off for IzzyMap (offers a Settings link).
    case denied
    /// Following, but no position yet. Not an error: Wi-Fi-only iPads have
    /// no GPS, and a fix can take a while outdoors.
    case noFix
    /// The pin button without a usable fix: never a guess at the map
    /// centre — the other way to place a pin instead.
    case noFixForPin
    /// The pin button while iOS is still asking for permission, or the
    /// first fix since it was given hasn't come yet: wait — or long-press.
    case waitingForPin
    /// The pin button with location access off: the other way to place a
    /// pin first, then Settings.
    case deniedForPin
    /// "Move to my location" without a usable fix (none yet, or iOS still
    /// asking): the other way to move it — never the long-press, which
    /// would place a second pin.
    case noFixForMove
    /// "Move to my location" with location access off.
    case deniedForMove

    /// (SwiftUI text: “long-press” carries a non-breaking hyphen, U+2011,
    /// so it never breaks across lines.)
    @MainActor var message: String {
        switch self {
        case .denied: "IzzyMap can’t use your location. You can turn on location access in Settings."
        case .noFix: "Your location isn’t available right now. The map still works." + (DeviceNoun.current == "iPad" ? " iPads without mobile data have no GPS." : "")
        case .noFixForPin: "Your location isn’t available yet. To place a pin, long\u{2011}press the map."
        case .waitingForPin: "Finding your location… You can also long\u{2011}press the map to place a pin."
        case .deniedForPin: "IzzyMap can’t use your location. Turn on location access in Settings, or long\u{2011}press the map to place a pin."
        case .noFixForMove: "Your location isn’t available yet. Use Move on map instead."
        case .deniedForMove: "IzzyMap can’t use your location. Turn on location access in Settings, or use Move on map."
        }
    }

    var symbol: String {
        switch self {
        case .denied, .deniedForPin, .deniedForMove: "location.slash"
        case .noFix, .noFixForPin, .waitingForPin, .noFixForMove: "location.magnifyingglass"
        }
    }

    /// Raised by the pin button or "Move to my location" (a fix arriving
    /// makes it moot).
    var isPinNotice: Bool { [.noFixForPin, .waitingForPin, .deniedForPin, .noFixForMove, .deniedForMove].contains(self) }

    /// The banner offers "Open Settings".
    var offersSettings: Bool { self == .denied || self == .deniedForPin || self == .deniedForMove }
}
