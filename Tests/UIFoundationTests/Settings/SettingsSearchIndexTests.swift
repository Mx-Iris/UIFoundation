#if Settings && os(macOS)

import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// How search matches a query against pages and items, and how it ranks what it found.
/// Everything here reads declarations only; no page is rendered.
@Suite("Settings search index")
struct SettingsSearchIndexTests {

    private struct ResultSummary: Equatable, CustomStringConvertible {
        let pageID: String
        let itemID: String?
        let matchQuality: SettingsSearchMatchQuality

        var description: String {
            "\(pageID)/\(itemID ?? "-") \(matchQuality)"
        }
    }

    private func summaries(_ results: [SettingsSearchResult]) -> [ResultSummary] {
        results.map { ResultSummary(pageID: $0.id.pageID, itemID: $0.id.itemID, matchQuality: $0.matchQuality) }
    }

    private func page(_ title: String, id: String) -> SettingsPage {
        SettingsPage(title, id: id, symbol: "gearshape") { Text(title) }
    }

    @Test("a query that is empty or only whitespace finds nothing")
    func emptyOrWhitespaceQueryHasNoResults() {
        let index = SettingsSearchIndex(pages: [
            page("General", id: "general")
                .searchKeywords(["preferences"])
                .searchItems { SettingsSearchItem("Launch at Login", id: "general.launch") },
        ])

        for query in ["", " ", "   ", "\n\t ", "\u{3000}"] {
            #expect(index.results(for: query).isEmpty, "query \(query.debugDescription)")
        }
    }

    @Test("page titles are searchable without any declaration")
    func pageTitlesMatchWithoutDeclarations() {
        let index = SettingsSearchIndex(pages: [
            page("General", id: "general"),
            page("Advanced", id: "advanced"),
        ])

        let results = index.results(for: "gen")

        #expect(results.count == 1)
        #expect(results.first?.id == SettingsSearchResult.ID(pageID: "general", itemID: nil))
        #expect(results.first?.title == "General")
        #expect(results.first?.pageTitle == "General")
        #expect(results.first?.matchQuality == .titleStartsWithQuery)
    }

    @Test("matching ignores case, diacritics and full-width forms, on both sides")
    func matchingIgnoresCaseDiacriticsAndWidth() {
        let index = SettingsSearchIndex(pages: [
            page("Editor", id: "editor").searchItems {
                SettingsSearchItem("Résumé Template", id: "editor.resume")
                SettingsSearchItem("Cafe Mode", id: "editor.cafe")
                SettingsSearchItem("ＡＢＣ Layout", id: "editor.abc")
            },
        ])

        func matchedItemIDs(_ query: String) -> [String?] {
            index.results(for: query).map(\.id.itemID)
        }

        #expect(matchedItemIDs("resume") == ["editor.resume"])
        #expect(matchedItemIDs("RÉSUMÉ") == ["editor.resume"])
        #expect(matchedItemIDs("ｒｅｓｕｍｅ") == ["editor.resume"])
        #expect(matchedItemIDs("café") == ["editor.cafe"])
        #expect(matchedItemIDs("CAFÉ MODE") == ["editor.cafe"])
        #expect(matchedItemIDs("abc") == ["editor.abc"])
        #expect(index.results(for: "Résumé Template").first?.matchQuality == .titleEqualsQuery)
        #expect(index.results(for: "resume   template").first?.matchQuality == .titleEqualsQuery)
    }

    private static let turkishLocale = Locale(identifier: "tr_TR")

    @Test(
        "under a Turkish locale an English title still matches English input, ranked as anywhere else",
        arguments: [
            ("index", SettingsSearchMatchQuality.titleStartsWithQuery),
            ("Index", .titleStartsWithQuery),
            ("indexing", .titleEqualsQuery),
        ]
    )
    func englishTitleMatchesUnderATurkishLocale(query: String, expectedMatchQuality: SettingsSearchMatchQuality) {
        let index = SettingsSearchIndex(pages: [page("Indexing", id: "indexing")], locale: Self.turkishLocale)

        #expect(
            summaries(index.results(for: query)) == [ResultSummary(pageID: "indexing", itemID: nil, matchQuality: expectedMatchQuality)],
            "query \(query.debugDescription)"
        )
    }

    @Test(
        "under a Turkish locale a Turkish title still matches Turkish input",
        arguments: [
            ("ışık", "light"),
            ("IŞIK", "light"),
            ("indir", "downloads"),
            ("İNDİR", "downloads"),
        ]
    )
    func turkishTitleMatchesUnderATurkishLocale(query: String, expectedPageID: String) {
        let index = SettingsSearchIndex(
            pages: [page("Işık", id: "light"), page("İndirilenler", id: "downloads")],
            locale: Self.turkishLocale
        )

        #expect(index.results(for: query).map(\.id.pageID) == [expectedPageID], "query \(query.debugDescription)")
    }

    @Test("a query word that begins a word inside the title matches")
    func wordPrefixMatchesInsideTitles() {
        let index = SettingsSearchIndex(pages: [
            page("Editor", id: "editor").searchItems {
                SettingsSearchItem("Show Line Numbers", id: "editor.lineNumbers")
                SettingsSearchItem("Auto-Save", id: "editor.autoSave")
            },
        ])

        #expect(summaries(index.results(for: "num")) == [
            ResultSummary(pageID: "editor", itemID: "editor.lineNumbers", matchQuality: .titleWordPrefixes),
        ])
        #expect(summaries(index.results(for: "num line")) == [
            ResultSummary(pageID: "editor", itemID: "editor.lineNumbers", matchQuality: .titleWordPrefixes),
        ])
        #expect(summaries(index.results(for: "save")) == [
            ResultSummary(pageID: "editor", itemID: "editor.autoSave", matchQuality: .titleWordPrefixes),
        ])
    }

    @Test("a query word found inside a word of the title matches, below a word prefix")
    func substringMatchesInsideWords() {
        let index = SettingsSearchIndex(pages: [
            page("Files", id: "files").searchItems {
                SettingsSearchItem("Autosave Interval", id: "files.autosave")
                SettingsSearchItem("Save Location", id: "files.location")
            },
        ])

        #expect(summaries(index.results(for: "save")) == [
            ResultSummary(pageID: "files", itemID: "files.location", matchQuality: .titleStartsWithQuery),
            ResultSummary(pageID: "files", itemID: "files.autosave", matchQuality: .titleSubstrings),
        ])
        #expect(summaries(index.results(for: "terv")) == [
            ResultSummary(pageID: "files", itemID: "files.autosave", matchQuality: .titleSubstrings),
        ])
    }

    @Test("every word of the query has to match the same candidate")
    func everyQueryWordMustMatch() {
        let index = SettingsSearchIndex(pages: [
            page("Appearance", id: "appearance")
                .searchKeywords(["color"])
                .searchItems {
                    SettingsSearchItem("Font Size", id: "appearance.fontSize")
                    SettingsSearchItem("Font Color", id: "appearance.fontColor")
                },
        ])

        #expect(index.results(for: "font color").map(\.id.itemID) == ["appearance.fontColor"])
        #expect(index.results(for: "font zebra").isEmpty)
        // "color" is the page's keyword, "size" the item's title: no single candidate has both.
        #expect(index.results(for: "size color").isEmpty)
    }

    @Test("keywords find pages and items their titles do not, below any title match")
    func keywordsFindWhatTitlesDoNot() {
        let index = SettingsSearchIndex(pages: [
            page("Appearance", id: "appearance")
                .searchKeywords(["theme", "dark mode"]),
            page("Editor", id: "editor").searchItems {
                SettingsSearchItem("Font Size", id: "editor.fontSize", keywords: ["zoom", "text scale"])
            },
        ])

        #expect(summaries(index.results(for: "dark")) == [
            ResultSummary(pageID: "appearance", itemID: nil, matchQuality: .keywordWordPrefixes),
        ])
        #expect(summaries(index.results(for: "zoom")) == [
            ResultSummary(pageID: "editor", itemID: "editor.fontSize", matchQuality: .keywordWordPrefixes),
        ])
        // One word from the title, one from a keyword.
        #expect(summaries(index.results(for: "font zoom")) == [
            ResultSummary(pageID: "editor", itemID: "editor.fontSize", matchQuality: .keywordWordPrefixes),
        ])
        #expect(summaries(index.results(for: "cale")) == [
            ResultSummary(pageID: "editor", itemID: "editor.fontSize", matchQuality: .keywordSubstrings),
        ])
    }

    @Test("an item does not match on the title of the page it sits on")
    func itemsDoNotMatchOnTheirPageTitle() {
        let index = SettingsSearchIndex(pages: [
            page("Editor", id: "editor").searchItems {
                SettingsSearchItem("Font Size", id: "editor.fontSize")
                SettingsSearchItem("Tab Width", id: "editor.tabWidth")
            },
        ])

        #expect(summaries(index.results(for: "editor")) == [
            ResultSummary(pageID: "editor", itemID: nil, matchQuality: .titleEqualsQuery),
        ])
        #expect(index.results(for: "editor font").isEmpty)

        let itemResult = index.results(for: "font").first
        #expect(itemResult?.title == "Font Size")
        #expect(itemResult?.pageTitle == "Editor")
    }

    @Test("results are ordered by match quality, whatever order they were declared in")
    func betterTiersRankFirst() {
        // Declared worst first, so declaration order alone would get it backwards.
        let index = SettingsSearchIndex(pages: [
            page("Rendering", id: "rendering").searchKeywords(["webfont cache"]),
            page("Typography", id: "typography").searchKeywords(["font family"]),
            page("Webfonts", id: "webfonts"),
            page("Default Font", id: "defaultFont"),
            page("Font Size", id: "fontSize"),
            page("Font", id: "font"),
        ])

        #expect(summaries(index.results(for: "font")) == [
            ResultSummary(pageID: "font", itemID: nil, matchQuality: .titleEqualsQuery),
            ResultSummary(pageID: "fontSize", itemID: nil, matchQuality: .titleStartsWithQuery),
            ResultSummary(pageID: "defaultFont", itemID: nil, matchQuality: .titleWordPrefixes),
            ResultSummary(pageID: "webfonts", itemID: nil, matchQuality: .titleSubstrings),
            ResultSummary(pageID: "typography", itemID: nil, matchQuality: .keywordWordPrefixes),
            ResultSummary(pageID: "rendering", itemID: nil, matchQuality: .keywordSubstrings),
        ])
        #expect(SettingsSearchMatchQuality.titleEqualsQuery < .keywordSubstrings)
    }

    @Test("equal matches keep declaration order, each page before its own items")
    func tiesKeepDeclarationOrderWithPagesBeforeTheirItems() {
        let index = SettingsSearchIndex(pages: [
            page("Lines", id: "lines").searchItems {
                SettingsSearchItem("Line Numbers", id: "lines.numbers")
                SettingsSearchItem("Line Height", id: "lines.height")
            },
            page("General", id: "general").searchItems {
                SettingsSearchItem("Launch at Login", id: "general.launch")
            },
            page("Line Endings", id: "endings").searchItems {
                SettingsSearchItem("Line Wrapping", id: "endings.wrapping")
            },
        ])

        let results = index.results(for: "line")

        #expect(summaries(results) == [
            ResultSummary(pageID: "lines", itemID: nil, matchQuality: .titleStartsWithQuery),
            ResultSummary(pageID: "lines", itemID: "lines.numbers", matchQuality: .titleStartsWithQuery),
            ResultSummary(pageID: "lines", itemID: "lines.height", matchQuality: .titleStartsWithQuery),
            ResultSummary(pageID: "endings", itemID: nil, matchQuality: .titleStartsWithQuery),
            ResultSummary(pageID: "endings", itemID: "endings.wrapping", matchQuality: .titleStartsWithQuery),
        ])
        #expect(results.map(\.declarationOrder) == results.map(\.declarationOrder).sorted())
        #expect(Set(results.map(\.declarationOrder)).count == results.count)
    }

    @Test("Chinese titles, which have no spaces, match by prefix and by substring")
    func chineseTitlesMatchByPrefixAndSubstring() {
        let index = SettingsSearchIndex(pages: [
            page("外观", id: "appearance")
                .searchKeywords(["主题、深色模式"])
                .searchItems {
                    SettingsSearchItem("字体大小", id: "appearance.fontSize")
                    SettingsSearchItem("显示行号", id: "appearance.lineNumbers")
                },
        ])

        #expect(summaries(index.results(for: "字体")) == [
            ResultSummary(pageID: "appearance", itemID: "appearance.fontSize", matchQuality: .titleStartsWithQuery),
        ])
        #expect(summaries(index.results(for: "大小")) == [
            ResultSummary(pageID: "appearance", itemID: "appearance.fontSize", matchQuality: .titleSubstrings),
        ])
        #expect(summaries(index.results(for: "行号")) == [
            ResultSummary(pageID: "appearance", itemID: "appearance.lineNumbers", matchQuality: .titleSubstrings),
        ])
        #expect(summaries(index.results(for: "外观")) == [
            ResultSummary(pageID: "appearance", itemID: nil, matchQuality: .titleEqualsQuery),
        ])
        // "、" separates words, so "深色" begins a keyword word; "模式" only sits inside one.
        #expect(summaries(index.results(for: "深色")) == [
            ResultSummary(pageID: "appearance", itemID: nil, matchQuality: .keywordWordPrefixes),
        ])
        #expect(summaries(index.results(for: "模式")) == [
            ResultSummary(pageID: "appearance", itemID: nil, matchQuality: .keywordSubstrings),
        ])
    }

    @Test("a page that repeats an item identifier keeps only the first item with it")
    func duplicateItemIdentifiersOnAPageKeepTheFirst() {
        let index = SettingsSearchIndex(pages: [
            page("Editor", id: "editor").searchItems {
                SettingsSearchItem("Font Size", id: "editor.font")
                SettingsSearchItem("Font Family", id: "editor.font")
                SettingsSearchItem("Font Smoothing", id: "editor.smoothing")
                SettingsSearchItem("Font Weight", id: "editor.font")
            },
            // Identifiers only have to be unique within a page.
            page("Terminal", id: "terminal").searchItems {
                SettingsSearchItem("Font Ligatures", id: "editor.font")
            },
        ])

        let results = index.results(for: "font")

        #expect(results.map(\.title) == ["Font Size", "Font Smoothing", "Font Ligatures"])
        #expect(results.filter { $0.id == SettingsSearchResult.ID(pageID: "editor", itemID: "editor.font") }.count == 1)
        #expect(Set(results.map(\.id)).count == results.count)
        #expect(index.results(for: "family").isEmpty)
        #expect(index.results(for: "weight").isEmpty)
    }

    @Test("hasDeclaredSearchEntries is true only once a page declares keywords or items")
    func hasDeclaredSearchEntriesOnlyWithKeywordsOrItems() {
        #expect(SettingsSearchIndex(pages: []).hasDeclaredSearchEntries == false)
        #expect(SettingsSearchIndex(pages: [page("General", id: "general")]).hasDeclaredSearchEntries == false)
        #expect(
            SettingsSearchIndex(pages: [
                page("General", id: "general").searchKeywords([]).searchItems {},
            ]).hasDeclaredSearchEntries == false
        )
        #expect(
            SettingsSearchIndex(pages: [
                page("General", id: "general"),
                page("Appearance", id: "appearance").searchKeywords(["theme"]),
            ]).hasDeclaredSearchEntries
        )
        #expect(
            SettingsSearchIndex(pages: [
                page("Editor", id: "editor").searchItems { SettingsSearchItem("Font Size", id: "editor.fontSize") },
                page("General", id: "general"),
            ]).hasDeclaredSearchEntries
        )
    }
}

#endif
