import Foundation

struct GlossaryEntry: Identifiable, Equatable, Codable, Sendable {
    let term: String
    let reading: String
    let meaning: String
    // Optional additions keep v0.2.2 data readable. Old entries are local-only.
    var aliases: String?
    var showInCaptions: Bool?
    var allowGeneration: Bool?
    // Only built-in entries carry reference material. Never serialize it into user defaults.
    var category: String?
    var example: String?
    var id: String { term }
    var displayName: String { reading.isEmpty || reading == term ? term : "\(term)（\(reading)）" }
    var synonyms: [String] {
        (aliases ?? "").components(separatedBy: CharacterSet(charactersIn: ",，、;；\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
enum ITGlossary {
    static let entries = GlossaryCatalog.entries
    static let categories = Set(entries.compactMap(\.category)).sorted()
    static let customLimit = 100
    private static let builtInIndex = GlossaryIndex(entries)
    private static let searchRows = entries.map { ($0, searchKey($0), key($0.term)) }
    private static let topics = Dictionary(searchRows.map { ($0.2, $0.0.category ?? "") }, uniquingKeysWith: { first, _ in first })

    static func normalized(_ entry: GlossaryEntry) -> GlossaryEntry? {
        let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
        let reading = entry.reading.trimmingCharacters(in: .whitespacesAndNewlines)
        let meaning = entry.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.count <= 80, !meaning.isEmpty, meaning.count <= 240,
              reading.count <= 120, !term.contains(where: { $0.isNewline }) else { return nil }
        guard (entry.aliases ?? "").count <= 240 else { return nil }
        return .init(term: term, reading: reading, meaning: meaning, aliases: entry.aliases,
                     showInCaptions: entry.showInCaptions, allowGeneration: entry.allowGeneration)
    }
    static func sanitize(_ custom: [GlossaryEntry]) -> [GlossaryEntry] {
        var result: [GlossaryEntry] = []
        var positions: [String: Int] = [:]
        for item in custom {
            guard let entry = normalized(item) else { continue }
            if let index = positions[entry.term] {
                result[index] = entry
            } else if result.count < customLimit {
                positions[entry.term] = result.count
                result.append(entry)
            }
        }
        return result
    }
    static func decode(_ data: Data) -> [GlossaryEntry] {
        sanitize((try? JSONDecoder().decode([GlossaryEntry].self, from: data)) ?? [])
    }
    static func encode(_ custom: [GlossaryEntry]) -> Data? {
        try? JSONEncoder().encode(sanitize(custom))
    }

    private static func foldWidthAndCase(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
    }
    static func key(_ value: String) -> String { foldKana(foldWidthAndCase(value)) }
    private static func foldKana(_ folded: String) -> String {
        var result = ""
        for scalar in folded.unicodeScalars {
            if (0x30A1...0x30F6).contains(scalar.value), let hira = UnicodeScalar(scalar.value - 0x60) {
                result.unicodeScalars.append(hira)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func searchKey(_ entry: GlossaryEntry) -> String {
        let values = [entry.term, entry.reading, entry.meaning] + entry.meaning.components(separatedBy: "／") + entry.synonyms
        return key(values.joined(separator: "\n"))
    }
    static func search(_ query: String, category: String? = nil, custom: [GlossaryEntry]) ->
        (custom: [GlossaryEntry], builtIns: [GlossaryEntry]) {
        let local = sanitize(custom)
        let names = Set(local.map { key($0.term) })
        let needle = key(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let selected = local.filter { item in
            (category == nil || topics[key(item.term)] == category) &&
                (needle.isEmpty || searchKey(item).contains(needle))
        }
        var exact: [GlossaryEntry] = []
        var partial: [GlossaryEntry] = []
        for (entry, index, name) in searchRows {
            guard category == nil || category == entry.category,
                  needle.isEmpty || index.contains(needle),
                  !names.contains(name) else { continue }
            if !needle.isEmpty && index.components(separatedBy: "\n").contains(needle) {
                exact.append(entry)
            } else { partial.append(entry) }
        }
        return (selected, exact + partial)
    }
    static func combined(custom: [GlossaryEntry]) -> [GlossaryEntry] {
        let result = search("", custom: custom)
        return result.builtIns + result.custom
    }

    static func generationMatches(in input: String, custom: [GlossaryEntry], builtIns: Bool) -> [GlossaryEntry] {
        find(input, custom: custom, builtIns: builtIns, generation: true, limit: 12)
    }

    static func matches(in japanese: String, limit: Int = 4, custom: [GlossaryEntry] = []) -> [GlossaryEntry] {
        find(japanese, custom: custom, builtIns: true, generation: false, limit: limit)
    }

    private static func find(_ input: String, custom: [GlossaryEntry], builtIns: Bool,
                             generation: Bool, limit: Int) -> [GlossaryEntry] {
        guard limit > 0, !input.isEmpty, builtIns || !custom.isEmpty else { return [] }
        let local = sanitize(custom)
        let overrides = Set(local.map { key($0.term) })
        let folded = foldWidthAndCase(input)
        let original = Array(folded)
        let text = Array(foldKana(folded))
        var occupied = Array(repeating: false, count: text.count)
        var hits: [(Int, GlossaryEntry)] = []
        var seen = Set<String>()

        // Reserve custom spans first, including local-only matches. A disabled override
        // must not expose the corresponding built-in term or a nested shorter term.
        func collect(_ index: GlossaryIndex, isCustom: Bool) {
            let preceding = hits.count
            var i = 0
            while i < text.count {
                // Skip suffixes of unrelated loanwords (カタログ → ログ, プレビュー → レビュー).
                if i > 0, i < original.count, GlossaryIndex.katakana(original[i - 1]),
                   GlossaryIndex.katakana(original[i]) { i += 1; continue }
                guard !occupied[i], let hit = index.longest(in: text, at: i) else { i += 1; continue }
                let end = i + hit.characters.count
                guard !occupied[i..<end].contains(true) else { i += 1; continue }
                if isCustom {
                    for j in i..<end { occupied[j] = true }
                }
                let entry = hit.entry
                let enabled = generation ? (!isCustom || entry.allowGeneration == true) : entry.showInCaptions != false
                if enabled, isCustom || !overrides.contains(hit.name), seen.insert(hit.name).inserted {
                    hits.append((i, entry))
                    if generation && hits.count >= limit { break }
                    if !generation && !isCustom && hits.count - preceding >= limit { break }
                }
                i = end
            }
        }
        if !local.isEmpty { collect(GlossaryIndex(local), isCustom: true) }
        if builtIns && (!generation || hits.count < limit) { collect(builtInIndex, isCustom: false) }
        if !generation { hits.sort { $0.0 < $1.0 } }
        return hits.prefix(limit).map { $0.1 }
    }

    // Ruby spans must refer to the original string, never a normalized alias or translation.
    private static let readingIndex = readingGroups(entries)
    private static func readingGroups(_ items: [GlossaryEntry]) -> [Character: [GlossaryEntry]] {
        var groups: [Character: [GlossaryEntry]] = [:]
        for entry in items.sorted(by: { $0.term.count > $1.term.count }) where !entry.reading.isEmpty {
            // Let the system segment long phrases instead of creating an unbreakable line.
            if entry.category != nil && entry.term.count > 8 { continue }
            if let first = entry.term.first { groups[first, default: []].append(entry) }
        }
        return groups
    }
    static func readings(in text: String, custom: [GlossaryEntry]) -> [(Range<String.Index>, String)] {
        let local = readingGroups(sanitize(custom))
        var spans: [(Range<String.Index>, String)] = []
        func match(at start: String.Index, in groups: [Character: [GlossaryEntry]]) -> GlossaryEntry? {
            let first = text[start]
            guard let candidates = groups[first] else { return nil }
            if start > text.startIndex {
                let previous = text[text.index(before: start)]
                if GlossaryIndex.katakana(first) && GlossaryIndex.katakana(previous) { return nil }
                if GlossaryIndex.asciiWord(first) && GlossaryIndex.asciiWord(previous) { return nil }
            }
            return candidates.first { entry in
                guard text[start...].hasPrefix(entry.term) else { return false }
                let end = text.index(start, offsetBy: entry.term.count)
                if let last = entry.term.last, GlossaryIndex.asciiWord(last), end < text.endIndex,
                   GlossaryIndex.asciiWord(text[end]) { return false }
                return true
            }
        }
        // Reserve custom readings even when a longer built-in starts earlier.
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let preferred = match(at: cursor, in: local)
            if let entry = preferred ?? match(at: cursor, in: readingIndex) {
                let end = text.index(cursor, offsetBy: entry.term.count)
                if preferred == nil, !local.isEmpty,
                   text[text.index(after: cursor)..<end].indices.contains(where: { match(at: $0, in: local) != nil }) {
                    cursor = text.index(after: cursor)
                    continue
                }
                spans.append((cursor..<end, entry.reading))
                cursor = end
            } else { cursor = text.index(after: cursor) }
        }
        return spans
    }
}

private struct GlossaryIndex: Sendable {
    struct Pattern: Sendable {
        let entry: GlossaryEntry
        let name: String
        let characters: [Character]
        let headword: Bool
    }
    private var groups: [Character: [Pattern]] = [:]

    init(_ entries: [GlossaryEntry]) {
        for entry in entries {
            let name = ITGlossary.key(entry.term)
            var variants = [entry.term] + entry.synonyms + entry.meaning.components(separatedBy: "／")
            // Very short readings such as しよう also occur frequently in ordinary speech.
            if entry.category == nil || entry.reading.count >= 4 { variants.append(entry.reading) }
            var seen = Set<String>()
            for variant in variants {
                let key = ITGlossary.key(variant.trimmingCharacters(in: .whitespacesAndNewlines))
                guard let first = key.first, seen.insert(key).inserted else { continue }
                groups[first, default: []].append(Pattern(entry: entry, name: name, characters: Array(key), headword: key == name))
            }
        }
    }

    static func katakana(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        return (0x30A1...0x30FA).contains(scalar.value) || scalar.value == 0x30FC
    }

    static func asciiWord(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_")
    }

    func longest(in text: [Character], at start: Int) -> Pattern? {
        guard let candidates = groups[text[start]] else { return nil }
        if start > 0, Self.asciiWord(text[start]), Self.asciiWord(text[start - 1]) { return nil }
        var best: Pattern?
        for pattern in candidates {
            let length = pattern.characters.count
            let end = start + length
            let previous = best?.characters.count ?? 0
            guard length > previous || (length == previous && pattern.headword && best?.headword == false),
                  end <= text.count,
                  text[start..<end].elementsEqual(pattern.characters) else { continue }
            if end < text.count, Self.asciiWord(text[end - 1]), Self.asciiWord(text[end]) { continue }
            best = pattern
        }
        return best
    }
}
