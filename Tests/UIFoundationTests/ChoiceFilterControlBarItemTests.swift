#if canImport(AppKit) && !targetEnvironment(macCatalyst) && AppKitPlus && canImport(AppKitPlus)

import AppKit
import AppKitPlus
import Testing
import UIFoundation

@Suite("ChoiceFilterControlBarItem")
@MainActor
struct ChoiceFilterControlBarItemTests {
    private enum Fruit: CaseIterable, CustomStringConvertible, Equatable {
        case apple
        case pear
        case plum

        var description: String {
            switch self {
            case .apple:
                "Apple"
            case .pear:
                "Pear"
            case .plum:
                "Plum"
            }
        }
    }

    private let image = NSImage(systemSymbolName: "line.3.horizontal.decrease", accessibilityDescription: nil)
    private let alternateImage = NSImage(systemSymbolName: "line.3.horizontal.decrease.circle.fill", accessibilityDescription: nil)

    private func makeItem() -> ChoiceFilterControlBarItem<Fruit> {
        ChoiceFilterControlBarItem<Fruit>(image: image, alternateImage: alternateImage)
    }

    private func listedItems(of item: ChoiceFilterControlBarItem<Fruit>) -> [NSMenuItem] {
        Array(item.menu?.items.dropFirst() ?? [])
    }

    private func choose(_ fruit: Fruit, in item: ChoiceFilterControlBarItem<Fruit>) throws {
        let menuItem = try #require(listedItems(of: item).first { $0.title == fruit.description })
        let target = try #require(menuItem.target as? NSObject)
        let action = try #require(menuItem.action)
        _ = target.perform(action, with: menuItem)
    }

    private func menuItemStates(of item: ChoiceFilterControlBarItem<Fruit>) -> [NSControl.StateValue] {
        listedItems(of: item).map(\.state)
    }

    @Test("its menu lists every case after an empty pull-down face item")
    func listsEveryCaseAfterEmptyFaceItem() throws {
        let item = makeItem()

        let face = try #require(item.menu?.items.first)
        #expect(face.title.isEmpty)
        #expect(face.image == nil)
        #expect(face.action == nil)

        #expect(listedItems(of: item).map(\.title) == ["Apple", "Pear", "Plum"])
        #expect(menuItemStates(of: item) == [.off, .off, .off])
        #expect(item.selectedChoice == nil)
        #expect(item.image === image)
    }

    @Test("choosing a case selects it, swaps image, and reports the new value")
    func choosingACaseTurnsItOn() throws {
        let item = makeItem()
        var reportedChoices: [Fruit?] = []
        item.selectionChanged = { reportedChoices.append($0) }

        try choose(.pear, in: item)
        #expect(item.selectedChoice == .pear)
        #expect(menuItemStates(of: item) == [.off, .on, .off])
        #expect(item.image === alternateImage)

        try choose(.plum, in: item)
        #expect(item.selectedChoice == .plum)
        #expect(menuItemStates(of: item) == [.off, .off, .on])
        #expect(reportedChoices == [.pear, .plum])
    }

    @Test("choosing the active case toggles selection back to nil")
    func choosingTheActiveCaseTurnsItOff() throws {
        let item = makeItem()
        var reportedChoices: [Fruit?] = []
        item.selectionChanged = { reportedChoices.append($0) }

        try choose(.apple, in: item)
        try choose(.apple, in: item)

        #expect(item.selectedChoice == nil)
        #expect(menuItemStates(of: item) == [.off, .off, .off])
        #expect(item.image === image)
        #expect(reportedChoices == [.apple, nil])
    }

    @Test("programmatically assigning selectedChoice updates UI without invoking selectionChanged")
    func programmaticAssignmentReportsNothing() {
        let item = makeItem()
        var reportedChoices: [Fruit?] = []
        item.selectionChanged = { reportedChoices.append($0) }

        item.selectedChoice = .plum
        #expect(menuItemStates(of: item) == [.off, .off, .on])
        #expect(item.image === alternateImage)

        item.selectedChoice = nil
        #expect(menuItemStates(of: item) == [.off, .off, .off])
        #expect(item.image === image)
        #expect(reportedChoices.isEmpty)
    }
}

#endif
