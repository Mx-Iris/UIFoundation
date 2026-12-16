#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import Foundation
import OSToolbox

/// Matches a search query against the pages of a settings window and the items they declare.
///
/// Built once from the page list; reads titles and search declarations only, never a page's
/// content. Every string is used as the host passed it — the library localizes nothing.
///
/// Matching rules:
/// - Query and candidate text are folded for case, diacritics and full-width forms, twice: with
///   the locale's rules and with none. A candidate matches if either folding matches, at the
///   better of the two tiers — under a Turkish locale `I` folds to a dotless `ı`, so an English
///   title would otherwise no longer match English input.
/// - The query splits into words at whitespace; every word has to match the same candidate.
/// - A page's candidate text is its title and its keywords. An item's is its own title and
///   keywords, never the title of the page it sits on.
/// - Words of a candidate are split at every character that is neither a letter nor a number,
///   so a run of Chinese or Japanese text is a single word and matches through the prefix and
///   substring tiers.
/// - Results are ordered by ``SettingsSearchMatchQuality``, ties by declaration order: pages
///   in page-list order, each page before its own items, items in the order they were declared.
/// - Item identifiers have to be unique within a page. When a page repeats one, the first item
///   with it stays and later ones are dropped, reported as a fault for each page and repeated
///   identifier every time an index is built — a repeated identifier would give two results the
///   same ``SettingsSearchResult/ID``.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchIndex {
    private struct Entry {
        let resultID: SettingsSearchResult.ID
        let title: String
        let pageTitle: String
        let declarationOrder: Int
        /// One per folding in ``foldingLocales``, in that order.
        let foldings: [FoldedCandidate]
    }

    /// An entry's title and keywords under one folding.
    private struct FoldedCandidate {
        let normalizedTitle: String
        let titleWords: [String]
        let normalizedKeywords: [String]
        let titleAndKeywordWords: [String]
    }

    /// The query under one folding.
    private struct FoldedQuery {
        let normalizedQuery: String
        let queryWords: [String]
    }

    private let entries: [Entry]

    /// The locale's folding, then one without locale rules.
    private let foldingLocales: [Locale?]

    /// Any page declares search keywords or items.
    let hasDeclaredSearchEntries: Bool

    /// - Parameter locale: Folds case, beside a folding without locale rules; tests pass one other
    ///   than the user's.
    init(pages: [SettingsPage], locale: Locale = .current) {
        let foldingLocales: [Locale?] = [locale, nil]
        var entries: [Entry] = []
        var hasDeclaredSearchEntries = false

        for page in pages {
            if !page.declaredSearchKeywords.isEmpty || !page.declaredSearchItems.isEmpty {
                hasDeclaredSearchEntries = true
            }
            entries.append(
                Self.makeEntry(
                    resultID: SettingsSearchResult.ID(pageID: page.id, itemID: nil),
                    title: page.title,
                    keywords: page.declaredSearchKeywords,
                    pageTitle: page.title,
                    declarationOrder: entries.count,
                    foldingLocales: foldingLocales
                )
            )
            var seenItemIDs: Set<SettingsSearchItem.ID> = []
            var reportedDuplicateItemIDs: Set<SettingsSearchItem.ID> = []
            for item in page.declaredSearchItems {
                guard seenItemIDs.insert(item.id).inserted else {
                    if reportedDuplicateItemIDs.insert(item.id).inserted {
                        #log(.fault, "Settings page '\(page.id, privacy: .public)' declares the search item identifier '\(item.id, privacy: .public)' more than once; search keeps the first item with it and drops the rest")
                    }
                    continue
                }
                entries.append(
                    Self.makeEntry(
                        resultID: SettingsSearchResult.ID(pageID: page.id, itemID: item.id),
                        title: item.title,
                        keywords: item.keywords,
                        pageTitle: page.title,
                        declarationOrder: entries.count,
                        foldingLocales: foldingLocales
                    )
                )
            }
        }

        self.entries = entries
        self.foldingLocales = foldingLocales
        self.hasDeclaredSearchEntries = hasDeclaredSearchEntries
    }

    /// The pages and items `query` finds, best first. Empty when the query is empty or only
    /// whitespace.
    func results(for query: String) -> [SettingsSearchResult] {
        let foldedQueries = foldingLocales.map { foldingLocale in
            let queryWords = Self.whitespaceSeparatedWords(in: Self.fold(query, locale: foldingLocale))
            return FoldedQuery(normalizedQuery: queryWords.joined(separator: " "), queryWords: queryWords)
        }
        // Folding never turns whitespace into anything else, so the foldings agree on emptiness.
        guard foldedQueries.allSatisfy({ !$0.queryWords.isEmpty }) else { return [] }

        var results: [SettingsSearchResult] = []
        for entry in entries {
            let matchQualities = zip(entry.foldings, foldedQueries).compactMap { candidate, foldedQuery in
                Self.matchQuality(of: candidate, query: foldedQuery)
            }
            guard let matchQuality = matchQualities.min() else { continue }
            results.append(
                SettingsSearchResult(
                    id: entry.resultID,
                    title: entry.title,
                    pageTitle: entry.pageTitle,
                    matchQuality: matchQuality,
                    declarationOrder: entry.declarationOrder
                )
            )
        }
        results.sort { first, second in
            (first.matchQuality, first.declarationOrder) < (second.matchQuality, second.declarationOrder)
        }
        return results
    }

    private static func matchQuality(of entry: FoldedCandidate, query: FoldedQuery) -> SettingsSearchMatchQuality? {
        let normalizedQuery = query.normalizedQuery
        let queryWords = query.queryWords
        if entry.normalizedTitle == normalizedQuery {
            return .titleEqualsQuery
        }
        if entry.normalizedTitle.hasPrefix(normalizedQuery) {
            return .titleStartsWithQuery
        }
        if queryWords.allSatisfy({ queryWord in
            entry.titleWords.contains { $0.hasPrefix(queryWord) }
        }) {
            return .titleWordPrefixes
        }
        if queryWords.allSatisfy({ entry.normalizedTitle.contains($0) }) {
            return .titleSubstrings
        }
        if queryWords.allSatisfy({ queryWord in
            entry.titleAndKeywordWords.contains { $0.hasPrefix(queryWord) }
        }) {
            return .keywordWordPrefixes
        }
        if queryWords.allSatisfy({ queryWord in
            entry.normalizedTitle.contains(queryWord)
                || entry.normalizedKeywords.contains { $0.contains(queryWord) }
        }) {
            return .keywordSubstrings
        }
        return nil
    }

    private static func makeEntry(
        resultID: SettingsSearchResult.ID,
        title: String,
        keywords: [String],
        pageTitle: String,
        declarationOrder: Int,
        foldingLocales: [Locale?]
    ) -> Entry {
        Entry(
            resultID: resultID,
            title: title,
            pageTitle: pageTitle,
            declarationOrder: declarationOrder,
            foldings: foldingLocales.map { foldingLocale in
                let normalizedTitle = normalize(title, locale: foldingLocale)
                let normalizedKeywords = keywords.map { normalize($0, locale: foldingLocale) }.filter { !$0.isEmpty }
                let titleWords = words(in: normalizedTitle)
                return FoldedCandidate(
                    normalizedTitle: normalizedTitle,
                    titleWords: titleWords,
                    normalizedKeywords: normalizedKeywords,
                    titleAndKeywordWords: titleWords + normalizedKeywords.flatMap(words(in:))
                )
            }
        )
    }

    /// Folded, with surrounding whitespace dropped and every run of whitespace inside made a
    /// single space, so that the whole-query tiers compare like with like.
    private static func normalize(_ text: String, locale: Locale?) -> String {
        whitespaceSeparatedWords(in: fold(text, locale: locale)).joined(separator: " ")
    }

    /// `nil` folds without locale rules.
    private static func fold(_ text: String, locale: Locale?) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
    }

    private static func whitespaceSeparatedWords(in text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func words(in text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// One page or item a query found.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
struct SettingsSearchResult: Identifiable, Hashable {
    struct ID: Hashable {
        let pageID: SettingsPage.ID
        /// `nil` for a page result.
        let itemID: SettingsSearchItem.ID?
    }

    let id: ID
    /// The page title for a page result, the item title for an item result.
    let title: String
    /// The title of the page the result opens.
    let pageTitle: String
    let matchQuality: SettingsSearchMatchQuality
    /// Position in the page list: a page, then its items, then the next page.
    let declarationOrder: Int
}

/// How well a candidate matches a query, best first. Every query word has to match for any tier.
enum SettingsSearchMatchQuality: Int, Comparable {
    /// The title is the whole query.
    case titleEqualsQuery
    /// The title begins with the whole query.
    case titleStartsWithQuery
    /// Every query word begins a word of the title.
    case titleWordPrefixes
    /// Every query word is found inside the title.
    case titleSubstrings
    /// Every query word begins a word of the title or of a keyword.
    case keywordWordPrefixes
    /// Every query word is found inside the title or a keyword.
    case keywordSubstrings

    static func < (left: SettingsSearchMatchQuality, right: SettingsSearchMatchQuality) -> Bool {
        left.rawValue < right.rawValue
    }
}

/// Carries the index's logger.
///
/// `@Loggable` sits here rather than on ``SettingsSearchIndex`` because its members are marked
/// available from macOS 11, more than the index; see `SettingsStoreLogging`.
@Loggable(subsystem: "UIFoundationSettingsUI", category: "SettingsSearchIndex")
protocol SettingsSearchIndexLogging {}

@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
extension SettingsSearchIndex: SettingsSearchIndexLogging {}

#endif
