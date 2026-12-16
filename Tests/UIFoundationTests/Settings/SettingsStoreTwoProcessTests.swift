#if Settings

import Foundation
import Testing

@testable import UIFoundationSettings

/// A model with two value-type branches and a property table, so the store
/// merges an external change branch by branch.
@Observable
@SettingsModel
private final class TwoProcessSettings {
    struct Appearance: Codable, Sendable, Equatable {
        var fontSize = 12
        var theme = "light"
    }

    struct Editor: Codable, Sendable, Equatable {
        var tabWidth = 4
        var wrapsLines = false
    }

    var appearance = Appearance()
    var editor = Editor()

    init(appearance: Appearance = Appearance(), editor: Editor = Editor()) {
        self.appearance = appearance
        self.editor = editor
    }

    private enum CodingKeys: String, CodingKey {
        case appearance
        case editor
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try container.decode(Appearance.self, forKey: .appearance)
        editor = try container.decode(Editor.self, forKey: .editor)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(editor, forKey: .editor)
    }
}

/// Polls instead of sleeping a fixed span: the store's work runs on the main
/// actor, which other suites keep busy in a full run.
@MainActor
private func waitUntil(
    timeLimit: Duration,
    _ condition: @MainActor () -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeLimit)
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// Runs `/bin/sh` in another process to replace `fileURL` atomically: write a
/// temporary file next to it, then `mv` it over the original. The paths and
/// the contents go through the environment, never into the script.
private func replaceFromAnotherProcess(
    fileURL: URL,
    contents: String
) async throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [
        "-c",
        #"printf '%s' "$SETTINGS_CONTENTS" > "$SETTINGS_TEMPORARY_FILE" && mv "$SETTINGS_TEMPORARY_FILE" "$SETTINGS_FILE""#,
    ]
    process.environment = [
        "SETTINGS_TEMPORARY_FILE": fileURL.deletingLastPathComponent().appendingPathComponent("Settings.json.tmp").path,
        "SETTINGS_FILE": fileURL.path,
        "SETTINGS_CONTENTS": contents,
    ]
    return try await withCheckedThrowingContinuation { continuation in
        process.terminationHandler = { finishedProcess in
            continuation.resume(returning: finishedProcess.terminationStatus)
        }
        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            continuation.resume(throwing: error)
        }
    }
}

/// End-to-end: a real file, the real file-system monitoring, and a second
/// process writing the file while this one holds an unsaved edit.
@MainActor
@Suite("SettingsStore across two processes")
struct SettingsStoreTwoProcessTests {
    @Test("an external process's write and an unsaved local edit end up merged in one file")
    func externalProcessAndLocalEditMergeIntoOneFile() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SettingsStoreTwoProcessTests-\(UUID().uuidString)")
        let fileURL = rootURL.appendingPathComponent("Settings").appendingPathComponent("Settings.json")
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let storedAppearance = TwoProcessSettings.Appearance(fontSize: 13, theme: "stored")
        let storedEditor = TwoProcessSettings.Editor(tabWidth: 2, wrapsLines: false)
        try JSONEncoder()
            .encode(TwoProcessSettings(appearance: storedAppearance, editor: storedEditor))
            .write(to: fileURL, options: [.atomic])

        // Long enough that the local edit is still unsaved when the external
        // write is read back.
        let store = SettingsStore(
            defaultValue: TwoProcessSettings(),
            storage: FileSystemSettingsStorage(fileURL: fileURL),
            autoSaveDelay: .seconds(2)
        )
        await store.load()
        try #require(store.value.appearance == storedAppearance)
        try #require(store.value.editor == storedEditor)

        // Branch A changes here and is not saved yet.
        let localAppearance = TwoProcessSettings.Appearance(fontSize: 18, theme: "local")
        store.value.appearance = localAppearance

        // Branch B changes in another process; A there is still the stored value.
        let externalEditor = TwoProcessSettings.Editor(tabWidth: 8, wrapsLines: true)
        let externalData = try JSONEncoder()
            .encode(TwoProcessSettings(appearance: storedAppearance, editor: externalEditor))
        let terminationStatus = try await replaceFromAnotherProcess(
            fileURL: fileURL,
            contents: String(decoding: externalData, as: UTF8.self)
        )
        try #require(terminationStatus == 0, "the other process failed to write the file")

        try #require(
            await waitUntil(timeLimit: .seconds(5)) { store.value.editor == externalEditor },
            "the external write never reached memory"
        )
        #expect(store.value.appearance == localAppearance, "reading the external write back lost the unsaved local edit")

        let mergedResultSaved = await waitUntil(timeLimit: .seconds(10)) {
            guard
                let data = try? Data(contentsOf: fileURL),
                let persisted = try? JSONDecoder().decode(TwoProcessSettings.self, from: data)
            else { return false }
            return persisted.appearance == localAppearance && persisted.editor == externalEditor
        }
        #expect(mergedResultSaved, "the file never held both the local edit and the external value")
    }
}

#endif
