#if Settings && os(macOS)

import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// What a page carries for search, declared beside it: keywords besides its
/// title, and the settings on it that search can find. Nothing here renders a
/// page — the declarations have to be readable without one.
@Suite("Settings search declarations")
struct SettingsSearchDeclarationTests {

    @Test("a page declared without search keywords or items carries none")
    func pageWithoutDeclarationsHasNoSearchEntries() {
        let page = SettingsPage("General", id: "general", symbol: "gearshape") { Text("General") }

        #expect(page.declaredSearchKeywords.isEmpty)
        #expect(page.declaredSearchItems.isEmpty)
    }

    @Test("searchKeywords adds to the keywords of earlier calls instead of replacing them")
    func searchKeywordsAppendAcrossCalls() {
        let page = SettingsPage("Appearance", id: "appearance", symbol: "paintpalette") { Text("Appearance") }
            .searchKeywords(["theme", "dark mode"])
            .searchKeywords(["colour"])

        #expect(page.declaredSearchKeywords == ["theme", "dark mode", "colour"])
        #expect(page.declaredSearchItems.isEmpty)
        #expect(page.id == "appearance")
        #expect(page.title == "Appearance")
    }

    @Test("searchItems adds to the items of earlier calls, keeping declaration order")
    func searchItemsAppendAcrossCallsInDeclarationOrder() {
        let page = SettingsPage("Editor", id: "editor", symbol: "text.alignleft") { Text("Editor") }
            .searchItems {
                SettingsSearchItem("Font Size", id: "editor.fontSize", keywords: ["text size", "zoom"])
                SettingsSearchItem("Tab Width", id: "editor.tabWidth")
            }
            .searchKeywords(["typing"])
            .searchItems {
                SettingsSearchItem("Line Numbers", id: "editor.lineNumbers")
            }

        #expect(page.declaredSearchItems.map(\.id) == ["editor.fontSize", "editor.tabWidth", "editor.lineNumbers"])
        #expect(page.declaredSearchItems.map(\.title) == ["Font Size", "Tab Width", "Line Numbers"])
        #expect(page.declaredSearchItems[0].keywords == ["text size", "zoom"])
        #expect(page.declaredSearchItems[1].keywords.isEmpty)
        #expect(page.declaredSearchKeywords == ["typing"])
    }

    @Test("the item builder supports if, if-else, for, arrays and if #available")
    func searchItemsBuilderSupportsIfForAndAvailability() {
        func makeItems(
            includesOptional: Bool,
            prefersFirstBranch: Bool,
            workspaceNames: [String]
        ) -> [SettingsSearchItem] {
            let page = SettingsPage("Workspaces", id: "workspaces", symbol: "folder") { Text("Workspaces") }
                .searchItems {
                    SettingsSearchItem("Always", id: "always")
                    if includesOptional {
                        SettingsSearchItem("Optional", id: "optional")
                    }
                    if prefersFirstBranch {
                        SettingsSearchItem("First", id: "first")
                    } else {
                        SettingsSearchItem("Second", id: "second")
                    }
                    for workspaceName in workspaceNames {
                        SettingsSearchItem(workspaceName, id: "workspace.\(workspaceName)")
                    }
                    [SettingsSearchItem("From Array", id: "fromArray")]
                    if #available(macOS 14.0, *) {
                        SettingsSearchItem("Available", id: "available")
                    }
                    if #available(macOS 999.0, *) {
                        SettingsSearchItem("Unavailable", id: "unavailable")
                    }
                }
            return page.declaredSearchItems
        }

        #expect(
            makeItems(includesOptional: true, prefersFirstBranch: true, workspaceNames: ["Alpha", "Beta"]).map(\.id)
                == ["always", "optional", "first", "workspace.Alpha", "workspace.Beta", "fromArray", "available"]
        )
        #expect(
            makeItems(includesOptional: false, prefersFirstBranch: false, workspaceNames: []).map(\.id)
                == ["always", "second", "fromArray", "available"]
        )
    }

    @Test("the three existing page initializers compile as before and declare nothing")
    func existingPageInitializersStillCompileUnchanged() {
        @SettingsPageBuilder
        func makePages() -> [SettingsPage] {
            SettingsPage("General", symbol: "gearshape") { Text("General") }
            SettingsPage("Theme", id: "theme", symbol: "paintpalette", tint: .purple) { Text("Theme") }
            SettingsPage("Plain", plainSymbol: "star") { Text("Plain") }
            SettingsPage("Custom", id: "custom", icon: .text("Cu", tint: nil)) { Text("Custom") }
            SettingsPage("Searchable", id: "searchable", symbol: "magnifyingglass") { Text("Searchable") }
                .searchKeywords(["find"])
        }

        let pages = makePages()

        #expect(pages.map(\.id) == ["General", "theme", "Plain", "custom", "searchable"])
        #expect(pages.map(\.title) == ["General", "Theme", "Plain", "Custom", "Searchable"])
        #expect(pages.dropLast().allSatisfy { $0.declaredSearchKeywords.isEmpty && $0.declaredSearchItems.isEmpty })
        #expect(pages.last?.declaredSearchKeywords == ["find"])
    }

    @Test("an item's identifier is the one it was given, never derived from its title")
    func itemIdentifierIsExplicit() {
        let item = SettingsSearchItem("Font Size", id: "editor.fontSize")
        let sameIdentifierOtherTitle = SettingsSearchItem("Schriftgröße", id: "editor.fontSize")

        #expect(item.id == "editor.fontSize")
        #expect(item.title == "Font Size")
        #expect(item.keywords.isEmpty)
        #expect(item != sameIdentifierOtherTitle)
        #expect(item.id == sameIdentifierOtherTitle.id)
    }
}

#endif
