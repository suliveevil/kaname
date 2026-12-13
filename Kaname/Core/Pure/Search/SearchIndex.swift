import Foundation

/// Search corpus built once per catalog so typing stays cheap: titles (latin and pinyin),
/// pinyin initials, menu path levels, chords, key names and modifier names are all
/// precomputed.
///
/// **Bytes, not strings.** Every haystack is stored as lowercased UTF-8 bytes and compared
/// byte for byte. The palette scores its whole corpus on every keystroke, and the old
/// `String`-based matcher spent most of that time inside ICU: `range(of:)` builds a collation
/// search per call, and `distance(from:to:)` walks grapheme clusters to count a substring
/// offset. On a 3,000-row corpus a four-token query cost tens of milliseconds. UTF-8 is
/// self-synchronising, so a byte-level match can only start on a character boundary (a
/// continuation byte can never equal the leading byte of a token character), and the ranking
/// is unchanged.
///
/// **One buffer, not eight arrays per row.** Each document appends its haystacks into a single
/// `[UInt8]` and records where each one starts and ends. The previous shape allocated 8–24
/// small arrays per row — 24,000 heap allocations for a 3,000-row catalog, and that corpus is
/// rebuilt on the main actor — while every haystack is now just a range into one buffer.
/// `ArraySlice` was considered and rejected: its indices are the underlying array's, which
/// makes every inner loop depend on where the haystack happens to sit.
nonisolated struct SearchCorpus {
    nonisolated struct Document {
        let item: BindingItem
        /// Every haystack of this row, concatenated.
        let buffer: [UInt8]
        /// The command's own name, lowercased: latin, pinyin and latin initials.
        let titleRanges: [Range<Int>]
        /// Chord, key names and modifier words. Title forms are deliberately *not* repeated
        /// here: a title hit already outranks a generic-haystack hit by `titleBonus`, so the
        /// duplicate could only ever lose the `max` and cost a second scan per token.
        let plainRanges: [Range<Int>]
        /// Menu path levels, nearest ancestor first: `["Appearance", "View"]` for
        /// View › Appearance › ….
        ///
        /// One range per level instead of one joined string, because the weight of a match
        /// depends on which level it happened in — see `score(token:document:)`.
        let groupRanges: [Range<Int>]
        let modifiers: ModifierSet
        /// Chord key names. Usually one, never more than the steps in a chord, so a plain
        /// array is the right container: a `Set` meant hashing a string per lookup plus a
        /// hash-table allocation per row, which was measurable in corpus build time.
        let keyTokens: [String]
        /// One bit per printable ASCII byte (32…95) that occurs anywhere in this document's
        /// haystacks. A token that needs a character this document does not contain can never
        /// match it — not as a prefix, a substring, or a subsequence — so the whole document
        /// is skipped with one integer AND before any haystack is touched. Documents with
        /// non-ASCII text simply carry those bytes outside the mask, and a token containing
        /// one is never pruned by it.
        let asciiMask: UInt64
    }

    /// A query term with the two forms the matcher needs, resolved once per query instead of
    /// once per document: the alias switch used to run 3,000 times for one keystroke.
    nonisolated struct QueryToken {
        let text: String
        let bytes: [UInt8]
        let modifier: ModifierSet?
        /// The document-side prune mask for this token, or nil when any of its bytes is
        /// outside the printable ASCII range the mask covers.
        let pruneMask: UInt64?
    }

    let documents: [Document]

    init(items: [BindingItem], style: KeyFormatter.Style) {
        documents = items.map { Self.makeDocument($0, style: style) }
    }

    func search(_ query: String, limit: Int = 60) -> [BindingItem] {
        // Checked before the first use of `limit`, not after the empty-query branch:
        // `prefix(_:)` traps on a negative length, so an illegal argument would kill the
        // process instead of returning no rows.
        guard limit > 0 else { return [] }
        let tokens = Self.queryTokens(in: query)
        guard !tokens.isEmpty else { return documents.prefix(limit).map(\.item) }
        // A bounded insertion, not a full sort: the palette shows 60 rows of a few thousand,
        // and ordering every hit to keep the first page made each keystroke O(n log n) in the
        // comparison that is itself expensive (`localizedCaseInsensitiveCompare`). Most hits
        // stop at the length check below without a search.
        var top: [(item: BindingItem, score: Int)] = []
        top.reserveCapacity(min(limit, documents.count))
        for document in documents {
            guard let score = Self.score(tokens: tokens, document: document) else { continue }
            let candidate = (item: document.item, score: score)
            if top.count == limit, !Self.ranksBefore(candidate, top[top.count - 1]) { continue }
            var low = 0
            var high = top.count
            while low < high {
                let mid = (low + high) / 2
                if Self.ranksBefore(candidate, top[mid]) { high = mid } else { low = mid + 1 }
            }
            top.insert(candidate, at: low)
            if top.count > limit { top.removeLast() }
        }
        return top.map(\.item)
    }

    /// Which rows a query matches, in corpus (original sequence) order.
    ///
    /// The panel filter asks only "does this row survive"; its rows are then ordered by the
    /// panel sequence, so ranking every hit is pure waste. This path shares the token
    /// resolution and `fuzzy` with the ranked one but stops at the first haystack that
    /// answers each term — the predicate is the same, the arithmetic is not.
    ///
    /// The match set is identical to the scoring path's, term for term; the tests pin that
    /// equivalence rather than trusting the two loops to stay in step.
    func matchingItems(for query: String) -> [BindingItem] {
        let tokens = Self.queryTokens(in: query)
        guard !tokens.isEmpty else { return documents.map(\.item) }
        var result: [BindingItem] = []
        result.reserveCapacity(documents.count)
        for document in documents where Self.matches(tokens: tokens, document: document) {
            result.append(document.item)
        }
        return result
    }

    /// The boolean half of the matcher, for callers that only have two strings.
    ///
    /// The corpus itself never goes back through here: it has already paid for the bytes.
    static func contains(token: String, in haystack: String) -> Bool {
        let hay = Array(haystack.lowercased().utf8)
        return fuzzy(
            token: Array(token.lowercased().utf8),
            haystack: hay,
            range: 0..<hay.count
        ) != nil
    }

    /// The result list's total order: score, then title, then id.
    ///
    /// The id is the last word so two rows that tie on score and title cannot swap places
    /// between keystrokes. `sort` gave no such guarantee — it is not stable — and the
    /// bounded insertion above needs a total order to be deterministic.
    private static func ranksBefore(
        _ lhs: (item: BindingItem, score: Int),
        _ rhs: (item: BindingItem, score: Int)
    ) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        let byTitle = lhs.item.title.localizedCaseInsensitiveCompare(rhs.item.title)
        if byTitle != .orderedSame { return byTitle == .orderedAscending }
        return lhs.item.id < rhs.item.id
    }

    // MARK: - Tokens

    /// Splits a query into unordered AND terms. `+` works as a separator too, so
    /// "cmd+opt+x" and "op cm x" both work.
    static func tokens(in query: String) -> [String] {
        query
            .lowercased()
            .replacingOccurrences(of: "+", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    static func queryTokens(in query: String) -> [QueryToken] {
        tokens(in: query).map { token -> QueryToken in
            let bytes = Array(token.utf8)
            var mask: UInt64 = 0
            var covered = true
            for byte in bytes {
                if byte >= 32, byte <= 95 {
                    mask |= UInt64(1) << UInt64(byte - 32)
                } else {
                    covered = false
                }
            }
            return QueryToken(
                text: token,
                bytes: bytes,
                modifier: modifierAlias(token),
                pruneMask: covered && !bytes.isEmpty ? mask : nil
            )
        }
    }

    /// Whole-word alias match, including glyphs and the short forms people type into
    /// search ("com", "sft"). Deliberately not shared with the config scanners: their
    /// grammars differ (substrings, hyper/meh, key-descriptor semantics).
    static func modifierAlias(_ token: String) -> ModifierSet? {
        switch token {
        case "cmd", "command", "cm", "com", "⌘": return .command
        case "opt", "option", "alt", "op", "⌥": return .option
        case "ctrl", "control", "ctl", "ct", "⌃": return .control
        case "shift", "sft", "sh", "⇧": return .shift
        default: return nil
        }
    }

    // MARK: - Scoring

    /// Scoring weights. Named because the ranking is a contract: a title match must
    /// outrank a menu-path match, and an exact key token must outrank a fuzzy one —
    /// the tests pin the ordering, these names say what each number is for.
    private enum Score {
        static let modifierAlias = 600
        static let keyToken = 550
        static let titleBonus = 90
        static let exactHaystack = 2_000
        static let prefixHaystack = 1_500
        static let substringBase = 1_200
        static let substringOffsetCap = 200
        static let subsequenceBase = 600
        static let subsequenceGapPenalty = 4
        static let subsequenceFloor = 50
    }

    static func score(tokens: [QueryToken], document: Document) -> Int? {
        var total = 0
        for token in tokens {
            guard let value = score(token: token, document: document) else { return nil }
            total += value
        }
        return total
    }

    /// The match-only path: same predicate as `score`, but it stops at the first haystack
    /// that answers instead of scanning every one to maximize the value. The panel filter
    /// uses this for the whole visible list on every keystroke, and it is precisely the
    /// difference between "does this row survive" and "how well does it rank".
    static func matches(tokens: [QueryToken], document: Document) -> Bool {
        for token in tokens {
            guard matches(token: token, document: document) else { return false }
        }
        return true
    }

    static func matches(token: QueryToken, document: Document) -> Bool {
        if let mask = token.pruneMask, document.asciiMask & mask != mask { return false }
        if let modifier = token.modifier, document.modifiers.contains(modifier) { return true }
        if document.keyTokens.contains(token.text) { return true }
        for range in document.titleRanges
        where fuzzy(token: token.bytes, haystack: document.buffer, range: range) != nil {
            return true
        }
        for range in document.groupRanges
        where fuzzy(token: token.bytes, haystack: document.buffer, range: range) != nil {
            return true
        }
        for range in document.plainRanges
        where fuzzy(token: token.bytes, haystack: document.buffer, range: range) != nil {
            return true
        }
        return false
    }

    static func score(token: QueryToken, document: Document) -> Int? {
        // A token that needs a byte this document never contains cannot match it in any
        // form; one integer AND replaces eight haystack scans.
        if let mask = token.pruneMask, document.asciiMask & mask != mask { return nil }
        var best: Int?

        if let modifier = token.modifier, document.modifiers.contains(modifier) {
            best = Score.modifierAlias
        }
        if document.keyTokens.contains(token.text) {
            best = max(best ?? 0, Score.keyToken)
        }
        for range in document.titleRanges {
            if let value = fuzzy(token: token.bytes, haystack: document.buffer, range: range) {
                best = max(best ?? 0, value + Score.titleBonus)
            }
        }
        // The menu path still counts, but a match in it never outranks a match in the
        // command's own name: the leaf is what the user is looking for, an ancestor only
        // says where it lives. Even the nearest level is halved, and each level further
        // up halves again ("View › Appearance › …" scores its "View" at a quarter) —
        // Menu-Bar-Search weights ancestors the same way, `levelAdjust *= 2` per level.
        for (level, range) in document.groupRanges.enumerated() {
            if let value = fuzzy(token: token.bytes, haystack: document.buffer, range: range) {
                best = max(best ?? 0, Self.halved(value, by: level + 1))
            }
        }
        for range in document.plainRanges {
            if let value = fuzzy(token: token.bytes, haystack: document.buffer, range: range) {
                best = max(best ?? 0, value)
            }
        }
        return best
    }

    /// `value / 2^halvings`, rounded half away from zero — the integer form of the old
    /// `(Double(value) / pow(2, n)).rounded()`, which ran one `pow` per menu level per token
    /// per document.
    static func halved(_ value: Int, by halvings: Int) -> Int {
        guard halvings > 0 else { return value }
        let divisor = 1 << halvings
        return (value + divisor / 2) / divisor
    }

    /// Exact, prefix, substring, then subsequence — in that order, because that is the
    /// ranking. Byte comparisons only: see the type comment for why that is equivalent.
    ///
    /// `range` slices one document's shared buffer. Bounds are carried explicitly rather
    /// than using `ArraySlice`, whose indices are the underlying buffer's and would make
    /// every inner loop depend on where a haystack happens to sit.
    static func fuzzy(token: [UInt8], haystack: [UInt8], range: Range<Int>) -> Int? {
        let start = range.lowerBound
        let end = range.upperBound
        let hayCount = end - start
        guard hayCount > 0, !token.isEmpty else { return nil }
        let tokenCount = token.count

        if tokenCount <= hayCount {
            if sameBytes(token, haystack, at: start) {
                return tokenCount == hayCount ? Score.exactHaystack : Score.prefixHaystack
            }
            if let offset = firstOffset(of: token, in: haystack, from: start, to: end) {
                // The scan returns a byte offset; the score has always counted characters,
                // so convert before comparing with the cap. For ASCII they are identical;
                // for a CJK title this keeps the penalty the same as before the rewrite.
                return Score.substringBase
                    - min(characterCount(in: haystack, range: start..<offset), Score.substringOffsetCap)
            }
        }
        // Subsequence: every token byte in order, gaps measured in characters so the score
        // matches what `String.distance(from:to:)` used to produce.
        var gaps = 0
        var cursor = start
        var matched = 0
        while matched < tokenCount {
            guard let found = firstOffset(of: token[matched], in: haystack, from: cursor, to: end) else {
                return nil
            }
            gaps += characterCount(in: haystack, range: cursor..<found)
            cursor = found + 1
            matched += 1
        }
        return max(Score.subsequenceFloor, Score.subsequenceBase - gaps * Score.subsequenceGapPenalty)
    }

    /// Whether `needle` is a prefix of the haystack beginning at `start` (byte for byte).
    static func sameBytes(_ needle: [UInt8], _ haystack: [UInt8], at start: Int) -> Bool {
        var index = 0
        while index < needle.count {
            if haystack[start + index] != needle[index] { return false }
            index += 1
        }
        return true
    }

    /// First byte offset of `needle` inside `haystack[start..<end]`, or nil.
    ///
    /// Naive scan with a first-byte filter. The corpus is short strings (titles, chord
    /// renderings), and ICU's search was thousands of times more expensive than this even
    /// on its slow path.
    static func firstOffset(
        of needle: [UInt8],
        in haystack: [UInt8],
        from start: Int,
        to end: Int
    ) -> Int? {
        guard !needle.isEmpty else { return start }
        if needle.count == 1 {
            return firstOffset(of: needle[0], in: haystack, from: start, to: end)
        }
        let limit = end - needle.count
        guard limit >= start else { return nil }
        let first = needle[0]
        var index = start
        while index <= limit {
            if haystack[index] == first, matches(needle, haystack, at: index) { return index }
            index += 1
        }
        return nil
    }

    private static func firstOffset(of byte: UInt8, in haystack: [UInt8], from start: Int, to end: Int) -> Int? {
        var index = start
        while index < end {
            if haystack[index] == byte { return index }
            index += 1
        }
        return nil
    }

    private static func matches(_ needle: [UInt8], _ haystack: [UInt8], at offset: Int) -> Bool {
        var index = 1
        while index < needle.count {
            if haystack[offset + index] != needle[index] { return false }
            index += 1
        }
        return true
    }

    /// Number of characters (UTF-8 leading bytes) in `range`.
    static func characterCount(in bytes: [UInt8], range: Range<Int>) -> Int {
        var count = 0
        for index in range where bytes[index] & 0xC0 != 0x80 {
            count += 1
        }
        return count
    }

    // MARK: - Documents

    static func makeDocument(_ item: BindingItem, style: KeyFormatter.Style) -> Document {
        var buffer: [UInt8] = []
        buffer.reserveCapacity(192)

        func append(_ text: String) -> Range<Int>? {
            guard !text.isEmpty else { return nil }
            let start = buffer.count
            Self.appendLowercased(text, to: &buffer)
            guard buffer.count > start else { return nil }
            return start..<buffer.count
        }

        var titleRanges: [Range<Int>] = []
        if let range = append(item.title) { titleRanges.append(range) }
        for form in Pinyin.forms(of: item.title) {
            if let range = append(form) { titleRanges.append(range) }
        }
        if let range = append(latinInitials(of: item.title)) { titleRanges.append(range) }

        var plainRanges: [Range<Int>] = []
        if let range = append(KeyFormatter.render(item.chord, style: style)) { plainRanges.append(range) }
        if let range = append(item.chord.steps.compactMap { $0.key?.raw }.joined(separator: " ")) {
            plainRanges.append(range)
        }

        let modifiers = item.chord.steps.first?.modifiers ?? []
        var modifierWords: [String] = []
        for modifier in modifiers.ordered {
            modifierWords.append(KeyFormatter.word(for: modifier))
            modifierWords.append(KeyFormatter.symbol(for: modifier))
        }
        if let range = append(modifierWords.joined(separator: " ")) { plainRanges.append(range) }

        // The path used to be one joined haystack, which scored "View › Appearance" in the
        // same bucket as the command's own title. Per level instead, nearest first.
        var groupRanges: [Range<Int>] = []
        for level in item.group.reversed() {
            if let range = append(level) { groupRanges.append(range) }
        }

        let keyTokens = item.chord.steps.compactMap { $0.key?.raw }
        var asciiMask: UInt64 = 0
        for byte in buffer where byte >= 32 && byte <= 95 {
            asciiMask |= UInt64(1) << UInt64(byte - 32)
        }
        return Document(
            item: item,
            buffer: buffer,
            titleRanges: titleRanges,
            plainRanges: plainRanges,
            groupRanges: groupRanges,
            modifiers: modifiers,
            keyTokens: keyTokens,
            asciiMask: asciiMask
        )
    }

    /// Appends the lowercased UTF-8 of `text` without allocating an intermediate `String`:
    /// plain ASCII is lowered byte by byte, anything else falls back to `lowercased()`
    /// because Unicode case mapping is not a byte operation.
    private static func appendLowercased(_ text: String, to buffer: inout [UInt8]) {
        var allASCII = true
        for byte in text.utf8 where byte >= 0x80 {
            allASCII = false
            break
        }
        if allASCII {
            for byte in text.utf8 {
                buffer.append(byte >= 0x41 && byte <= 0x5A ? byte + 32 : byte)
            }
        } else {
            buffer.append(contentsOf: text.lowercased().utf8)
        }
    }

    /// First scalars of each alphanumeric word in `title`, lowercased.
    ///
    /// This used to call `components(separatedBy: CharacterSet.alphanumerics.inverted)`, which
    /// allocates an array of substrings for every row — on a 3,000-row catalog that was a
    /// measurable share of rebuilding the corpus.
    private static func latinInitials(of title: String) -> String {
        // Build the string directly rather than collecting scalars into an array first: this
        // runs once per row of the corpus, and the intermediate array was a heap allocation
        // per row.
        var initials = ""
        var words = 0
        var inWord = false
        for scalar in title.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                if !inWord {
                    initials.unicodeScalars.append(scalar)
                    words += 1
                    inWord = true
                }
            } else {
                inWord = false
            }
        }
        guard words > 1 else { return "" }
        return initials.lowercased()
    }
}

/// Chinese → pinyin forms used by the search corpus.
nonisolated enum Pinyin {
    static func forms(of text: String) -> [String] {
        guard text.unicodeScalars.contains(where: { $0.value > 0x2E80 }) else { return [] }
        guard let latin = text.applyingTransform(.mandarinToLatin, reverse: false) else { return [] }
        let folded = latin.folding(
            options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US")
        )
        let syllables = folded
            .split(whereSeparator: { $0.isWhitespace || $0 == "'" })
            .map(String.init)
        guard !syllables.isEmpty else { return [] }
        let full = syllables.joined().lowercased()
        let spaced = syllables.joined(separator: " ").lowercased()
        let initials = syllables.compactMap { $0.first }.map(String.init).joined().lowercased()
        return [full, spaced, initials].filter { !$0.isEmpty }
    }
}
