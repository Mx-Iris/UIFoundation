#if Settings && os(macOS)

import AppKit
import SwiftUI
import Testing

@testable import UIFoundationSettingsUI

/// The sizing rules a toolbar-style settings page follows, measured the way both toolbar
/// implementations consume them: through an `NSHostingController`'s fitting size.
@MainActor
@Suite("Settings toolbar page")
struct SettingsToolbarPageTests {
    private static let pageWidth: CGFloat = 530
    private static let unlimitedHeight: CGFloat = 100_000

    private static func formPage(rows: Int) -> SettingsPage {
        SettingsPage("Rows \(rows)", id: "rows.\(rows)", plainSymbol: "gearshape") {
            SettingsForm {
                Section("Section") {
                    ForEach(0 ..< rows, id: \.self) { index in
                        Toggle("Row \(index)", isOn: .constant(index.isMultiple(of: 2)))
                    }
                }
            }
        }
    }

    private static func fittingSize(of rootView: some View) -> CGSize {
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]
        hostingController.view.layoutSubtreeIfNeeded()
        return hostingController.view.fittingSize
    }

    private static func toolbarPageSize(rows: Int, maximumHeight: CGFloat = unlimitedHeight) -> CGSize {
        fittingSize(of: SettingsToolbarPage(page: formPage(rows: rows), width: pageWidth, maximumHeight: maximumHeight))
    }

    @Test("a short page reports its content height")
    func shortPageReportsItsContentHeight() {
        let pageSize = Self.toolbarPageSize(rows: 2)
        // The grouped form's own ideal height, which is what an NSHostingController reports for
        // it when nothing caps it (measured: 231 pt for these two rows on macOS 27.2).
        let formSize = Self.fittingSize(of: Self.formPage(rows: 2).content.frame(width: Self.pageWidth))

        #expect(pageSize.height > 0)
        #expect(pageSize.height == formSize.height, "page \(pageSize.height) pt, form \(formSize.height) pt")
    }

    @Test("a page with more rows reports a taller height")
    func tallerPageReportsATallerHeight() {
        let shortHeight = Self.toolbarPageSize(rows: 2).height
        let tallHeight = Self.toolbarPageSize(rows: 10).height

        #expect(tallHeight > shortHeight, "short \(shortHeight) pt, tall \(tallHeight) pt")
    }

    @Test("the height stops at the maximum")
    func heightStopsAtTheMaximum() {
        let uncappedHeight = Self.toolbarPageSize(rows: 10).height
        let cappedHeight = Self.toolbarPageSize(rows: 10, maximumHeight: 200).height

        #expect(uncappedHeight > 200, "uncapped \(uncappedHeight) pt")
        #expect(cappedHeight == 200)
    }

    /// Not a whole number of points tall, on a glass window that hangs macOS 26 as it opens.
    @Test("on glass a page is a whole number of points tall", arguments: [40, 40.25, 40.5, 40.75])
    func glassPageIsAWholeNumberOfPointsTall(rowHeight: CGFloat) {
        let page = SettingsPage("Fraction", plainSymbol: "gearshape") {
            SettingsForm { Text("Row").frame(height: rowHeight) }
        }
        func height(on background: SettingsConfiguration.Background) -> CGFloat {
            Self.fittingSize(of: SettingsToolbarPage(
                page: page,
                width: Self.pageWidth,
                maximumHeight: Self.unlimitedHeight,
                background: background
            )).height
        }

        #expect(height(on: .glass) == height(on: .standard).rounded(.up))
        #expect(height(on: .glass) == height(on: .glass).rounded(), "\(height(on: .glass)) pt")
    }

    /// The size of a two-row page offered `height` on `background`, beside the page's own height.
    private static func heights(
        offering height: (CGFloat) -> CGFloat,
        background: SettingsConfiguration.Background
    ) -> (taken: CGFloat, own: CGFloat) {
        let hostingController = NSHostingController(rootView: SettingsToolbarPage(
            page: formPage(rows: 2),
            width: pageWidth,
            maximumHeight: unlimitedHeight,
            background: background
        ))
        let ownHeight = hostingController.view.fittingSize.height
        return (hostingController.sizeThatFits(in: CGSize(width: pageWidth, height: height(ownHeight))).height, ownHeight)
    }

    @Test("on glass a page takes up the few points its window leaves over", arguments: [0.25, 1, 8, 16])
    func glassPageTakesUpWhatItsWindowLeavesOver(leftover: CGFloat) {
        let onGlass = Self.heights(offering: { $0 + leftover }, background: .glass)
        #expect(onGlass.taken == onGlass.own + leftover)

        let onStandard = Self.heights(offering: { $0 + leftover }, background: .standard)
        #expect(onStandard.taken == onStandard.own)
    }

    @Test("on glass a page still sizes its window by its own height")
    func glassPageKeepsItsOwnHeightOtherwise() {
        #expect(Self.heights(offering: { $0 }, background: .glass).own == Self.heights(offering: { $0 }, background: .standard).own)
        for offeredHeight: @Sendable (CGFloat) -> CGFloat in [{ _ in 0 }, { $0 - 10 }, { $0 + 40 }, { _ in 10_000 }] {
            let heights = Self.heights(offering: offeredHeight, background: .glass)
            #expect(heights.taken == heights.own, "offered \(offeredHeight(heights.own)) pt")
        }
    }

    @Test("the page is as wide as it is told")
    func widthIsTheConfiguredPageWidth() {
        #expect(Self.toolbarPageSize(rows: 2).width == Self.pageWidth)
        let narrowPage = SettingsToolbarPage(page: Self.formPage(rows: 2), width: 420, maximumHeight: Self.unlimitedHeight)
        #expect(Self.fittingSize(of: narrowPage).width == 420)
    }

    @Test("the page sees the toolbar style in its environment")
    func pageSeesToolbarStyleInItsEnvironment() {
        let recorder = SettingsStyleRecorder()
        let page = SettingsPage("Probe", plainSymbol: "gearshape") {
            SettingsStyleRecordingView(recorder: recorder)
        }

        _ = Self.fittingSize(of: SettingsToolbarPage(page: page, width: Self.pageWidth, maximumHeight: Self.unlimitedHeight))
        _ = Self.fittingSize(of: SettingsStyleRecordingView(recorder: recorder).frame(width: Self.pageWidth))

        #expect(recorder.recordedStyles.first == .toolbar)
        #expect(recorder.recordedStyles.last == .sidebar)
    }

    @Test("the cap leaves room for the title bar and toolbar on the screen")
    func maximumHeightLeavesRoomForWindowChrome() throws {
        let screen = try #require(NSScreen.main)
        #expect(SettingsToolbarPage.maximumHeight(on: screen) == screen.visibleFrame.height - SettingsToolbarPage.windowChromeAllowance)
    }
}

@MainActor
final class SettingsStyleRecorder {
    var recordedStyles: [SettingsConfiguration.Style] = []
}

/// Records the style it is evaluated under. A side effect in `body` is enough here: measuring a
/// hosting controller's fitting size evaluates it.
struct SettingsStyleRecordingView: View {
    let recorder: SettingsStyleRecorder

    @Environment(\.settingsStyle) private var settingsStyle

    var body: some View {
        MainActor.assumeIsolated {
            if recorder.recordedStyles.last != settingsStyle {
                recorder.recordedStyles.append(settingsStyle)
            }
        }
        return Text("Probe")
    }
}

#endif
