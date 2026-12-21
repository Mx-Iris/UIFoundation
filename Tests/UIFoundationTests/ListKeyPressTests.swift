#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundationToolbox

@Suite("List key presses")
@MainActor
struct ListKeyPressTests {
    @Test("Return and keypad Enter match isReturnKeyPress, unless a primary modifier is held")
    func returnKeyPresses() throws {
        #expect(try Self.keyPress(keyCode: 36, characters: "\r").box.isReturnKeyPress)
        #expect(try Self.keyPress(keyCode: 76, characters: "\u{3}", modifierFlags: .numericPad).box.isReturnKeyPress)
        #expect(try !Self.keyPress(keyCode: 36, characters: "\r", modifierFlags: .option).box.isReturnKeyPress)
        #expect(try !Self.keyPress(keyCode: 36, characters: "\r", modifierFlags: .shift).box.isReturnKeyPress)
        #expect(try !Self.keyPress(keyCode: 51, characters: "\u{7F}").box.isReturnKeyPress)
        #expect(try !Self.keyPress(keyCode: 36, characters: "\r", type: .keyUp).box.isReturnKeyPress)
    }

    @Test("Delete and Forward Delete match isDeleteKeyPress, unless a primary modifier is held")
    func deleteKeyPresses() throws {
        #expect(try Self.keyPress(keyCode: 51, characters: "\u{7F}").box.isDeleteKeyPress)
        let forwardDeleteCharacter = String(Character(try #require(UnicodeScalar(NSDeleteFunctionKey))))
        #expect(try Self.keyPress(keyCode: 117, characters: forwardDeleteCharacter, modifierFlags: .function).box.isDeleteKeyPress)
        #expect(try !Self.keyPress(keyCode: 51, characters: "\u{7F}", modifierFlags: .command).box.isDeleteKeyPress)
        #expect(try !Self.keyPress(keyCode: 51, characters: "\u{7F}", modifierFlags: .control).box.isDeleteKeyPress)
        #expect(try !Self.keyPress(keyCode: 36, characters: "\r").box.isDeleteKeyPress)
        #expect(try !Self.keyPress(keyCode: 51, characters: "\u{7F}", type: .keyUp).box.isDeleteKeyPress)
    }

    private static func keyPress(
        keyCode: UInt16,
        characters: String,
        modifierFlags: NSEvent.ModifierFlags = [],
        type: NSEvent.EventType = .keyDown
    ) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifierFlags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
    }
}

#endif
