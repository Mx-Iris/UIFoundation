#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundationToolbox

/// Writes through `NSPasteboard.box` on a pasteboard of its own, never the
/// general one, so a test run does not touch the user's clipboard. The
/// `writeToPasteboard()` helpers write to the general pasteboard and go through
/// the same `write(_:)` covered here.
@Suite("Writing through NSPasteboard.box")
@MainActor
struct PasteboardBoxWritingTests {
    private func withPrivatePasteboard(_ body: (NSPasteboard) throws -> Void) rethrows {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("UIFoundationTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        try body(pasteboard)
    }

    @Test("setting strings writes them")
    func settingStringsWritesThem() {
        withPrivatePasteboard { pasteboard in
            pasteboard.box.strings = ["first", "second"]
            #expect(pasteboard.box.strings == ["first", "second"])
        }
    }

    @Test("setting URLs writes them")
    func settingURLsWritesThem() throws {
        try withPrivatePasteboard { pasteboard in
            let url = try #require(URL(string: "https://example.com/page"))
            pasteboard.box.urls = [url]
            #expect(pasteboard.box.urls == [url])
        }
    }

    @Test("setting file URLs writes them")
    func settingFileURLsWritesThem() {
        withPrivatePasteboard { pasteboard in
            let fileURL = URL(fileURLWithPath: "/tmp/UIFoundationTests-file.txt")
            pasteboard.box.fileURLs = [fileURL]
            #expect(pasteboard.box.fileURLs == [fileURL])
        }
    }

    @Test("writing nothing leaves the pasteboard's contents alone")
    func writingNothingLeavesContentsAlone() {
        withPrivatePasteboard { pasteboard in
            pasteboard.clearContents()
            pasteboard.setString("kept", forType: .string)

            pasteboard.box.strings = []
            pasteboard.box.strings = nil

            #expect(pasteboard.string(forType: .string) == "kept")
        }
    }
}

#endif
