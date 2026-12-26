import Foundation

/// A match the identifier offered for a logged plant, as it was then: the
/// names and shares are kept, never recomputed — a later model may answer
/// differently.
public struct LoggedCandidate: Codable, Sendable, Hashable {
    public var name: String
    public var common: String?
    public var family: String?
    public var p: Double
    /// The Understorey Network profile's species key, when the guide has one.
    public var key: String?

    public init(name: String, common: String? = nil, family: String? = nil, p: Double, key: String? = nil) {
        self.name = name
        self.common = common
        self.family = family
        self.p = p
        self.key = key
    }

    public static func encode(_ list: [LoggedCandidate]) -> String {
        (try? JSONEncoder().encode(list)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    /// An unreadable list (a newer build's) is an empty one.
    public static func decode(_ text: String) -> [LoggedCandidate] {
        (try? JSONDecoder().decode([LoggedCandidate].self, from: Data(text.utf8))) ?? []
    }
}

/// Tags of logged plants: free words, several per plant, stored as one
/// string (a line each — CloudKit fields stay plain strings).
public enum PlantTags {
    /// Longest tag kept (a chip, not a sentence).
    public static let limit = 40

    /// Trimmed, inner whitespace collapsed, a leading "#" dropped; nil when
    /// nothing is left.
    public static func clean(_ raw: String) -> String? {
        var words = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while words.hasPrefix("#") { words.removeFirst() }
        words = String(words.trimmingCharacters(in: .whitespaces).prefix(limit)).trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : words
    }

    public static func parse(_ stored: String) -> [String] { adding(stored, to: [], separators: "\n") }

    public static func stored(_ tags: [String]) -> String { tags.joined(separator: "\n") }

    /// What was typed joins `tags`: commas separate several, and one she
    /// has already (in any case) isn't added twice.
    public static func adding(_ typed: String, to tags: [String], separators: String = ",\n") -> [String] {
        var out = tags
        for part in typed.split(whereSeparator: { separators.contains($0) }) {
            guard let tag = clean(String(part)), !out.contains(where: { same($0, tag) }) else { continue }
            out.append(tag)
        }
        return out
    }

    public static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    /// Every tag in use with how many plants carry it: most used first,
    /// then A–Z. Spellings differing only in case count as one (the first
    /// one met is shown).
    public static func inUse(_ lists: [[String]]) -> [(tag: String, count: Int)] {
        var shown: [String: (tag: String, count: Int)] = [:]
        for tag in lists.joined() {
            let key = tag.lowercased()
            shown[key] = (shown[key]?.tag ?? tag, (shown[key]?.count ?? 0) + 1)
        }
        return shown.values.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.tag.localizedCaseInsensitiveCompare($1.tag) == .orderedAscending
        }
    }
}

/// The plant log as a diary: day by day, newest first.
public enum PlantDiary {
    public struct Day<Item> {
        /// The day's start.
        public let date: Date
        /// Newest first.
        public let items: [Item]
        /// Where the day was, when all its plants with a place agree.
        public let area: String?
    }

    public static func days<Item>(_ items: [Item], date: (Item) -> Date, area: (Item) -> String,
                                  calendar: Calendar = .current) -> [Day<Item>] {
        Dictionary(grouping: items) { calendar.startOfDay(for: date($0)) }
            .map { day, list in
                let areas = Set(list.map(area).filter { !$0.isEmpty })
                return Day(date: day, items: list.sorted { date($0) > date($1) }, area: areas.count == 1 ? areas.first : nil)
            }
            .sorted { $0.date > $1.date }
    }

    /// Every word of `query` starts a word somewhere in `fields` (case and
    /// accents ignored); an empty query matches everything.
    public static func matches(_ query: String, fields: [String]) -> Bool {
        func words(_ s: String) -> [String] {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let have = fields.flatMap(words)
        return words(query).allSatisfy { q in have.contains { $0.hasPrefix(q) } }
    }
}
