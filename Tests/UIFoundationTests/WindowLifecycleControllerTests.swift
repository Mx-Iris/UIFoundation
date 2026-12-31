#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import Testing
import AppKit
@testable import UIFoundationAppKit

/// Drives the controller with windows that never go on screen: each says by itself whether it is
/// visible, and the app around them is a stand-in.
@Suite("WindowLifecycleController", .serialized)
@MainActor
struct WindowLifecycleControllerTests {
    // MARK: Opening the app again

    @Test("without a primary window, opening the app again shows the delegate's window and activates the app")
    func reopeningShowsTheWindow() {
        let application = StubApplication()
        let windowController = NSWindowController(window: StubWindow())
        application.presentation = .window(windowController)

        #expect(application.controller.handleReopen() == false)
        #expect(application.askedReasons == [.reopen])
        #expect(windowController.window?.isVisible == true)
        #expect(application.isActive)
    }

    @Test("a visible primary window leaves the reopen to AppKit")
    func reopeningWithAVisibleWindow() {
        let application = StubApplication()
        application.windows = [StubWindow(isShown: true)]

        #expect(application.controller.handleReopen())
        #expect(application.askedReasons.isEmpty)
    }

    @Test("a miniaturized window comes back, and nobody is asked")
    func reopeningWithAMiniaturizedWindow() {
        let application = StubApplication()
        let window = StubWindow(isInDock: true)
        application.windows = [window]

        #expect(application.controller.handleReopen() == false)
        #expect(window.isVisible)
        #expect(!window.isMiniaturized)
        #expect(application.askedReasons.isEmpty)
        #expect(application.isActive)
    }

    @Test("the ordered out window of an open document comes back, though a settings window is visible")
    func reopeningWithAnOrderedOutDocument() {
        let application = StubApplication(declaresDocumentTypes: true)
        let settingsWindow = StubWindow(isShown: true)
        let document = NSDocument()
        let documentWindow = StubWindow()
        document.addWindowController(NSWindowController(window: documentWindow))
        application.windows = [settingsWindow, documentWindow]

        #expect(application.controller.handleReopen() == false)
        #expect(documentWindow.isVisible)
        #expect(application.askedReasons.isEmpty)
    }

    @Test("a hidden app is left to AppKit")
    func reopeningAHiddenApplication() {
        let application = StubApplication()
        application.isHidden = true

        #expect(application.controller.handleReopen())
        #expect(application.askedReasons.isEmpty)
    }

    @Test("without a delegate everything is left to AppKit")
    func withoutADelegate() {
        let application = StubApplication()
        application.controller.delegate = nil

        #expect(application.controller.handleReopen())
        #expect(application.controller.shouldOpenUntitledDocument())
    }

    @Test("an answer of nothing shows nothing and does not activate the app")
    func showingNothing() {
        let application = StubApplication()
        application.presentation = .nothing

        #expect(application.controller.handleReopen() == false)
        #expect(!application.isActive)
    }

    @Test("a window made on the spot is kept while it shows")
    func keepsTheWindowController() {
        let application = StubApplication()
        weak var windowController: NSWindowController?
        autoreleasepool {
            let madeOnTheSpot = NSWindowController(window: StubWindow())
            windowController = madeOnTheSpot
            application.presentation = .window(madeOnTheSpot)
            _ = application.controller.handleReopen()
            application.presentation = .nothing
        }
        #expect(windowController != nil)
    }

    // MARK: Launching

    @Test("launching asks for the launch, and keeps AppKit from opening a document")
    func launching() {
        let application = StubApplication()
        application.presentation = .custom { application.customPresentationCount += 1 }

        #expect(application.controller.shouldOpenUntitledDocument() == false)
        #expect(application.askedReasons == [.launch])
        #expect(application.customPresentationCount == 1)
        #expect(application.isActive)
    }

    @Test("an untitled document at launch is AppKit's to open")
    func launchingWithAnUntitledDocument() {
        let application = StubApplication()
        application.presentation = .untitledDocument

        #expect(application.controller.shouldOpenUntitledDocument())
        #expect(application.openedDocumentCount == 0)
    }

    @Test("an untitled document on reopening is the controller's to open")
    func reopeningWithAnUntitledDocument() {
        let application = StubApplication()
        application.presentation = .untitledDocument

        #expect(application.controller.handleReopen() == false)
        #expect(application.openedDocumentCount == 1)
    }

    @Test("a request that comes with the reopen event asks for the reopen")
    func untitledRequestWhileReopening() {
        let application = StubApplication()
        application.presentation = .nothing
        application.currentAppleEvent = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )

        #expect(application.controller.shouldOpenUntitledDocument() == false)
        #expect(application.askedReasons == [.reopen])
    }

    @Test("a menu bar app comes to the front when it is launched, though the system turns its request down", arguments: [true, false])
    func launchingAMenuBarApp(updatesActivationPolicy: Bool) {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = updatesActivationPolicy
        application.presentation = .window(NSWindowController(window: StubWindow()))

        #expect(application.controller.shouldOpenUntitledDocument() == false)
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("a menu bar app that puts the launch off comes to the front once it shows its window")
    func launchingAMenuBarAppLater() {
        let application = StubApplication()
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()
        #expect(application.activations.isEmpty)

        application.presentation = .window(NSWindowController(window: StubWindow()))
        application.controller.resumePendingPresentation()
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("an app launched without a Dock icon comes to the front though it has given itself one by then")
    func launchingAnAppThatTookADockIcon() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.activationPolicies = [.regular]
        application.presentation = .window(NSWindowController(window: StubWindow()))

        #expect(application.controller.shouldOpenUntitledDocument() == false)
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("a menu bar app comes to the front for the untitled document AppKit opens as it is launched")
    func launchingAMenuBarAppWithAnUntitledDocument() {
        let application = StubApplication()
        application.presentation = .untitledDocument

        #expect(application.controller.shouldOpenUntitledDocument())
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("a menu bar app that puts the launch off comes to the front for the window it shows by itself meanwhile")
    func launchingAMenuBarAppThatShowsItsOwnWindow() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()

        application.showOwnWindow()
        #expect(application.activations.first == .ignoringOtherApps)
        #expect(!application.activations.contains(.cooperative))
    }

    @Test("a menu bar app asks to come to the front again, once, when its window shows after the first request", arguments: [true, false])
    func launchingAMenuBarAppWhoseWindowShowsLater(updatesActivationPolicy: Bool) {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = updatesActivationPolicy
        application.presentation = .custom {}
        _ = application.controller.shouldOpenUntitledDocument()
        #expect(application.activations == [.ignoringOtherApps])

        application.showOwnWindow()
        #expect(application.activations == [.ignoringOtherApps, .ignoringOtherApps])
        application.showOwnWindow()
        #expect(application.activations == [.ignoringOtherApps, .ignoringOtherApps])
    }

    @Test("a menu bar app that has come to the front does not ask again when its window shows")
    func launchingAMenuBarAppThatIsInFront() {
        let application = StubApplication()
        application.presentation = .custom {}
        _ = application.controller.shouldOpenUntitledDocument()
        application.isFrontmost = true
        application.post(NSApplication.didBecomeActiveNotification, nil)
        application.isFrontmost = false

        application.showOwnWindow()
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("an app that gave its Dock icon up as it was launching, and puts the launch off, still comes to the front once it hears of the moment it had there")
    func launchingAnAppThatGaveItsDockIconUpLater() {
        let application = StubApplication()
        application.isActive = true
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()
        application.post(NSApplication.didBecomeActiveNotification, nil)

        application.presentation = .window(NSWindowController(window: StubWindow()))
        application.controller.resumePendingPresentation()
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("a menu bar app that was in front before AppKit asked does not insist on it for a window that shows later")
    func launchingAMenuBarAppThatWasInFront() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        // It showed an alert as it was launching, say, and the user has gone to another app since.
        application.isActive = true
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()
        application.isActive = false

        application.presentation = .window(NSWindowController(window: StubWindow()))
        application.controller.resumePendingPresentation()
        application.showOwnWindow()
        #expect(application.activations == [.cooperative])
    }

    @Test("an app that gave its Dock icon up as it was launching comes to the front, though it still takes itself for active")
    func launchingAnAppThatGaveItsDockIconUp() {
        // The system brought it to the front as one with a Dock icon, and took it away again since.
        let application = StubApplication(launchesWithoutDockIcon: false)
        application.isActive = true
        application.presentation = .window(NSWindowController(window: StubWindow()))

        #expect(application.controller.shouldOpenUntitledDocument() == false)
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("a menu bar app that is hidden before it came to the front stays hidden, and comes to the front with its window after that")
    func hidingAMenuBarAppThatIsComingForward() {
        let application = StubApplication()
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()

        application.isHidden = true
        let window = StubWindow(isInDock: true)
        application.windows = [window]
        application.post(NSWindow.didChangeOcclusionStateNotification, window)
        #expect(application.activations.isEmpty)

        application.isHidden = false
        application.post(NSWindow.didChangeOcclusionStateNotification, window)
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("a menu bar app that shows nothing as it is launched stays behind, and does not push in front with a window later")
    func launchingAMenuBarAppWithNothingToShow() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.presentation = .nothing
        _ = application.controller.shouldOpenUntitledDocument()
        #expect(application.activations.isEmpty)

        application.showOwnWindow()
        #expect(application.activations == [.cooperative])
    }

    @Test("a menu bar app launched at login, which nobody is asked about, does not push in front with its own window")
    func launchingAMenuBarAppAtLogin() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.controller.automaticallyUpdatesActivationPolicy = true

        application.showOwnWindow()
        #expect(application.activations == [.cooperative])
    }

    @Test("a menu bar app comes to the front with a primary window it already had when it is launched")
    func launchingAMenuBarAppBesideItsWindow() {
        // AppKit asks beside a panel, which it does not count, and an app may count one as primary.
        let withWindow = StubApplication()
        withWindow.windows = [StubWindow(isShown: true)]
        #expect(withWindow.controller.shouldOpenUntitledDocument() == false)
        #expect(withWindow.activations == [.ignoringOtherApps])
        #expect(withWindow.askedReasons.isEmpty)

        let withWindowInTheDock = StubApplication()
        withWindowInTheDock.windows = [StubWindow(isInDock: true)]
        #expect(withWindowInTheDock.controller.shouldOpenUntitledDocument() == false)
        #expect(withWindowInTheDock.activations == [.ignoringOtherApps])
    }

    @Test("an app with a Dock icon leaves it to the system whether it comes to the front when it is launched")
    func launchingAnAppWithADockIcon() {
        let application = StubApplication()
        application.activationPolicies = [.regular]
        application.presentation = .window(NSWindowController(window: StubWindow()))

        #expect(application.controller.shouldOpenUntitledDocument() == false)
        application.showOwnWindow()
        #expect(application.activations == [.cooperative])
    }

    @Test("an app with a Dock icon asks for nothing when AppKit opens its untitled document at launch")
    func launchingAnAppWithADockIconAndAnUntitledDocument() {
        let application = StubApplication()
        application.activationPolicies = [.regular]
        application.presentation = .untitledDocument

        #expect(application.controller.shouldOpenUntitledDocument())
        #expect(application.activations.isEmpty)
    }

    @Test("a menu bar app leaves it to the system whether it comes to the front when it is opened again")
    func reopeningAMenuBarApp() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.presentation = .window(NSWindowController(window: StubWindow()))

        #expect(application.controller.handleReopen() == false)
        #expect(application.activations == [.cooperative])
    }

    // MARK: Later

    @Test("a request put off is asked again, once, when it is resumed")
    func resuming() {
        let application = StubApplication()
        application.presentation = .later
        #expect(application.controller.shouldOpenUntitledDocument() == false)
        #expect(!application.isActive)

        let windowController = NSWindowController(window: StubWindow())
        application.presentation = .window(windowController)
        application.controller.resumePendingPresentation()
        application.controller.resumePendingPresentation()

        #expect(application.askedReasons == [.launch, .launch])
        #expect(windowController.window?.isVisible == true)
    }

    @Test("a request put off is dropped when a primary window is open by the time it is resumed")
    func resumingTooLate() {
        let application = StubApplication()
        application.presentation = .later
        _ = application.controller.handleReopen()

        application.windows = [StubWindow(isShown: true)]
        application.controller.resumePendingPresentation()
        application.windows = []
        application.controller.resumePendingPresentation()

        #expect(application.askedReasons == [.reopen])
    }

    @Test("a request resumed while the app is hidden waits, and is dropped when a window comes back with the app")
    func resumingWhileHiddenWithAWindow() {
        let application = StubApplication()
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()

        let window = StubWindow()
        application.windows = [window]
        application.isHidden = true
        application.controller.resumePendingPresentation()
        #expect(application.askedReasons == [.launch])

        application.isHidden = false
        window.place(isShown: true, isInDock: false)
        application.post(NSApplication.didUnhideNotification, nil)
        application.runLaterBlocks()
        #expect(application.askedReasons == [.launch])
    }

    @Test("a request resumed while the app is hidden is asked again once it is unhidden without a window")
    func resumingWhileHiddenWithoutAWindow() {
        let application = StubApplication()
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()

        application.isHidden = true
        application.controller.resumePendingPresentation()
        application.isHidden = false
        application.presentation = .nothing
        application.post(NSApplication.didUnhideNotification, nil)
        application.runLaterBlocks()
        #expect(application.askedReasons == [.launch, .launch])
    }

    @Test("AppKit's request for a document is turned down while a primary window is open")
    func untitledRequestBesideAWindow() {
        // AppKit counts no panel as a window, so it asks for a document beside one the controller showed.
        let application = StubApplication()
        application.presentation = .window(NSWindowController(window: StubWindow()))
        _ = application.controller.handleReopen()
        application.windows = [StubWindow(isShown: true)]

        #expect(application.controller.handleReopen())
        #expect(application.controller.shouldOpenUntitledDocument() == false)
        #expect(application.askedReasons == [.reopen])
    }

    @Test("a document's window that was ordered out comes back when a hidden app is opened again")
    func reopeningAHiddenApplicationWithAnOrderedOutDocument() {
        let application = StubApplication(declaresDocumentTypes: true)
        let document = NSDocument()
        let documentWindow = StubWindow()
        document.addWindowController(NSWindowController(window: documentWindow))
        application.windows = [documentWindow]

        application.isHidden = true
        #expect(application.controller.handleReopen())
        // AppKit finds no window, unhides the app, and asks for a document.
        application.isHidden = false
        #expect(application.controller.shouldOpenUntitledDocument() == false)
        #expect(documentWindow.isVisible)
        #expect(application.askedReasons.isEmpty)
    }

    // MARK: Presenting if needed

    // AppKit asks nothing at launch when it has a file to open, and nobody does once that failed.
    @Test("a file that could not be opened as the app was launched is answered like a launch without one")
    func presentingAfterAFailedLaunch() {
        let application = StubApplication(declaresDocumentTypes: true)
        let windowController = NSWindowController(window: StubWindow())
        application.presentation = .welcomeWindow(windowController)

        application.presentIfNeeded()

        #expect(application.askedReasons == [.launch])
        #expect(windowController.window?.isVisible == true)
        #expect(application.isActive)
    }

    @Test("beside an open primary window nothing is needed, on screen or in the Dock", arguments: [true, false])
    func presentingBesideAWindow(isInDock: Bool) {
        let application = StubApplication()
        application.windows = [StubWindow(isShown: !isInDock, isInDock: isInDock)]

        application.presentIfNeeded()

        #expect(application.askedReasons.isEmpty)
        #expect(!application.isActive)
    }

    @Test("a window that was ordered out while its document is open comes back, and nobody is asked")
    func presentingBesideAnOrderedOutDocument() {
        let application = StubApplication(declaresDocumentTypes: true)
        let document = NSDocument()
        let documentWindow = StubWindow()
        document.addWindowController(NSWindowController(window: documentWindow))
        application.windows = [documentWindow]

        application.presentIfNeeded()

        #expect(documentWindow.isVisible)
        #expect(application.askedReasons.isEmpty)
    }

    @Test("only the first time is the launch: not after AppKit asked, a window showed, or the app was opened again", arguments: LaunchEnd.allCases)
    func presentingLater(launchEnd: LaunchEnd) {
        let application = StubApplication()
        application.presentation = .nothing
        switch launchEnd {
        case .asked:
            _ = application.controller.shouldOpenUntitledDocument()
        case .windowShowed:
            application.showOwnWindow()
            application.windows = []
        case .reopened:
            _ = application.controller.handleReopen()
        case .presented:
            application.presentIfNeeded()
        }

        application.presentIfNeeded()

        #expect(application.askedReasons.last == .reopen)
    }

    enum LaunchEnd: CaseIterable {
        case asked, windowShowed, reopened, presented
    }

    @Test("a request put off keeps its reason, and is still put off if the answer is later again")
    func presentingWhileARequestIsPutOff() {
        let application = StubApplication()
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()

        application.presentIfNeeded()
        application.presentation = .nothing
        application.controller.resumePendingPresentation()

        #expect(application.askedReasons == [.launch, .launch, .launch])
    }

    @Test("in a hidden menu bar app it waits until the app is unhidden, and comes to the front then")
    func presentingWhileHidden() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.presentation = .window(NSWindowController(window: StubWindow()))
        application.isHidden = true
        application.presentIfNeeded()
        #expect(application.askedReasons.isEmpty)

        application.isHidden = false
        application.post(NSApplication.didUnhideNotification, nil)
        application.runLaterBlocks()
        #expect(application.askedReasons == [.launch])
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("a document's window that was ordered out comes back once the hidden app is unhidden")
    func presentingWhileHiddenBesideAnOrderedOutDocument() {
        let application = StubApplication(declaresDocumentTypes: true)
        let document = NSDocument()
        let documentWindow = StubWindow()
        document.addWindowController(NSWindowController(window: documentWindow))
        application.windows = [documentWindow]
        application.isHidden = true
        application.presentIfNeeded()

        application.isHidden = false
        application.post(NSApplication.didUnhideNotification, nil)
        application.runLaterBlocks()
        #expect(documentWindow.isVisible)
        #expect(application.askedReasons.isEmpty)
    }

    // An alert that is up and an app that is about to terminate keep the run loop out of the default mode.
    @Test("it asks a turn of the run loop later, once for all calls until then")
    func presentingLaterInTheTurn() {
        let application = StubApplication()
        application.controller.presentIfNeeded()
        application.controller.presentIfNeeded()
        #expect(application.askedReasons.isEmpty)

        application.runLaterBlocks()
        #expect(application.askedReasons == [.launch])
    }

    @Test("a window that opens in the meantime is enough, and so is an answer to AppKit", arguments: [true, false])
    func presentingTooLate(answersAppKit: Bool) {
        let application = StubApplication()
        application.controller.presentIfNeeded()
        if answersAppKit {
            _ = application.controller.shouldOpenUntitledDocument()
        } else {
            application.showOwnWindow()
        }

        application.runLaterBlocks()
        #expect(application.askedReasons == (answersAppKit ? [.launch] : []))
    }

    @Test("an app launched at login was not launched by the user, and does not push in front")
    func presentingAfterALaunchAtLogin() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        let launch = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        launch.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)), forKeyword: AEKeyword(keyAEPropData))
        application.currentAppleEvent = launch
        application.post(NSApplication.didFinishLaunchingNotification, nil)
        application.currentAppleEvent = nil

        application.presentation = .window(NSWindowController(window: StubWindow()))
        application.presentIfNeeded()
        #expect(application.askedReasons == [.reopen])
        #expect(application.activations == [.cooperative])
    }

    @Test("a menu bar app that has been in front, as its alert was dismissed, does not push in front after that")
    func presentingAfterTheAppWasInFront() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.presentation = .window(NSWindowController(window: StubWindow()))
        application.isFrontmost = true
        application.post(NSApplication.didBecomeActiveNotification, nil)
        application.isFrontmost = false

        application.presentIfNeeded()
        #expect(application.askedReasons == [.launch])
        #expect(application.activations == [.cooperative])
    }

    @Test("the reason of a request put off does not outlive what it was about", arguments: [true, false])
    func presentingInPlaceOfAnOldRequest(launching: Bool) {
        let application = StubApplication(declaresDocumentTypes: true)
        application.presentation = .later
        if launching {
            _ = application.controller.shouldOpenUntitledDocument()
        }
        let (document, window) = application.addDocument()
        application.post(NSWindow.didBecomeMainNotification, window)
        application.close(document, window)
        application.presentation = .nothing

        application.presentIfNeeded()
        #expect(application.askedReasons.last == .reopen)
    }

    @Test("a menu bar app launched with a file it could not open comes to the front with its window")
    func presentingInAMenuBarApp() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.presentation = .window(NSWindowController(window: StubWindow()))

        application.presentIfNeeded()

        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("an untitled document is the controller's to open")
    func presentingAnUntitledDocument() {
        let application = StubApplication()
        application.presentation = .untitledDocument

        application.presentIfNeeded()

        #expect(application.openedDocumentCount == 1)
    }

    @Test("the reason stays past once the launch was put off, a window came and went, and it was put off again")
    func presentingAfterTheLaunchWasPutOffTwice() {
        let application = StubApplication()
        application.presentation = .later
        _ = application.controller.shouldOpenUntitledDocument()
        application.showOwnWindow()
        application.windows = []
        application.controller.resumePendingPresentation()

        application.presentIfNeeded()
        #expect(application.askedReasons == [.launch, .launch, .reopen])
    }

    // The app closes one document to open another, which cannot be opened.
    @Test("the last document that closes in the same turn does not take its place", arguments: [true, false])
    func presentingAsTheLastDocumentCloses(isHidden: Bool) {
        let application = StubApplication(declaresDocumentTypes: true)
        let (document, window) = application.addDocument()
        application.post(NSWindow.didBecomeMainNotification, window)
        application.isHidden = isHidden

        application.post(NSWindow.willCloseNotification, window)
        document.windowControllers.forEach(document.removeWindowController)
        window.close()
        application.presentIfNeeded()
        application.isHidden = false
        application.post(NSApplication.didUnhideNotification, nil)
        application.runLaterBlocks()

        #expect(application.askedReasons == (isHidden ? [.reopen] : [.lastDocumentClosed, .reopen]))
    }

    // Asked first about the document that closed, the app may do something that leaves it without a window.
    @Test("an answer to the last document closing that shows nothing does not take its place", arguments: [true, false])
    func presentingAfterAnAnswerThatShowsNothing(isUntitledDocument: Bool) {
        let application = StubApplication(declaresDocumentTypes: true)
        let (document, window) = application.addDocument()
        application.post(NSWindow.didBecomeMainNotification, window)
        application.presentation = isUntitledDocument ? .untitledDocument : .custom {}
        application.failsToOpenUntitledDocument = true

        application.post(NSWindow.willCloseNotification, window)
        document.windowControllers.forEach(document.removeWindowController)
        window.close()
        application.presentIfNeeded()
        application.runLaterBlocks()

        #expect(application.askedReasons == [.lastDocumentClosed, .reopen])
    }

    // The app presents the error as AppKit reports it, and says so, as it does for every file.
    @Test("an untitled document that cannot be opened is not asked for again")
    func presentingAnUntitledDocumentThatFails() {
        let application = StubApplication()
        application.presentation = .untitledDocument
        application.failsToOpenUntitledDocument = true

        application.presentIfNeeded()
        #expect(application.openedDocumentCount == 1)
    }

    @Test("what the app opens by itself is not asked for again when it fails")
    func presentingSomethingOfTheAppThatFails() {
        let application = StubApplication()
        application.presentation = .custom {
            application.customPresentationCount += 1
            if application.customPresentationCount < 5 {
                application.controller.presentIfNeeded()
            }
        }

        application.presentIfNeeded()
        #expect(application.customPresentationCount == 1)
    }

    @Test("an app that took its Dock icon away as it was launched comes to the front, though the system had it there for a moment")
    func presentingInAnAppThatGaveItsDockIconUp() {
        let application = StubApplication()
        application.presentation = .window(NSWindowController(window: StubWindow()))
        // The app hears of it when the system has long taken the front back, after it finished launching.
        application.post(NSApplication.didFinishLaunchingNotification, nil)
        application.post(NSApplication.didBecomeActiveNotification, nil)

        application.presentIfNeeded()
        #expect(application.activations == [.ignoringOtherApps])
    }

    @Test("an app with a Dock icon leaves it to the system whether it comes to the front")
    func presentingInAnAppWithADockIcon() {
        let application = StubApplication()
        application.activationPolicies = [.regular]
        application.presentation = .window(NSWindowController(window: StubWindow()))

        application.presentIfNeeded()
        #expect(application.activations == [.cooperative])
    }

    @Test("without a delegate, or as the app terminates, it shows nothing")
    func presentingWithNobodyToAsk() {
        let application = StubApplication(declaresDocumentTypes: true)
        let document = NSDocument()
        let documentWindow = StubWindow()
        document.addWindowController(NSWindowController(window: documentWindow))
        application.windows = [documentWindow]
        application.controller.delegate = nil
        application.presentIfNeeded()
        #expect(!documentWindow.isVisible)

        application.windows = []
        application.controller.delegate = application
        application.post(NSApplication.willTerminateNotification, nil)
        application.presentIfNeeded()

        #expect(application.askedReasons.isEmpty)
    }

    // MARK: The welcome window

    @Test("the welcome window closes once a document's window becomes main, not when the document is added")
    func welcomeWindowCloses() {
        let application = StubApplication(declaresDocumentTypes: true)
        let welcomeWindow = StubWindow()
        application.windows = [welcomeWindow]
        application.presentation = .welcomeWindow(NSWindowController(window: welcomeWindow))
        _ = application.controller.shouldOpenUntitledDocument()
        #expect(welcomeWindow.isVisible)

        application.post(NSWindow.didBecomeMainNotification, welcomeWindow)
        #expect(welcomeWindow.isVisible)

        let (document, documentWindow) = application.addDocument()
        application.post(NSWindow.didChangeOcclusionStateNotification, documentWindow)
        application.runLaterBlocks()
        #expect(welcomeWindow.isVisible)

        application.post(NSWindow.didBecomeMainNotification, documentWindow)
        #expect(!welcomeWindow.isVisible)
        withExtendedLifetime(document) {}
    }

    @Test("the welcome window does not take itself for another window when it becomes main as it shows")
    func welcomeWindowBecomesMain() {
        let application = StubApplication()
        let welcomeWindow = StubWindow()
        welcomeWindow.didShow = { application.post(NSWindow.didBecomeMainNotification, welcomeWindow) }
        application.presentation = .welcomeWindow(NSWindowController(window: welcomeWindow))

        _ = application.controller.handleReopen()
        #expect(welcomeWindow.isVisible)
        welcomeWindow.didShow = nil
    }

    @Test("the welcome window stays when a window that is not primary becomes main")
    func welcomeWindowStays() {
        let application = StubApplication(declaresDocumentTypes: true)
        let welcomeWindow = StubWindow()
        application.presentation = .welcomeWindow(NSWindowController(window: welcomeWindow))
        _ = application.controller.handleReopen()

        application.post(NSWindow.didBecomeMainNotification, StubWindow(isShown: true))
        #expect(welcomeWindow.isVisible)
    }

    @Test("an ordinary window stays when another becomes main")
    func ordinaryWindowStays() {
        let application = StubApplication()
        let window = StubWindow()
        application.presentation = .window(NSWindowController(window: window))
        _ = application.controller.handleReopen()

        application.post(NSWindow.didBecomeMainNotification, StubWindow(isShown: true))
        #expect(window.isVisible)
    }

    @Test("a window shown as an ordinary one stays, though it was the welcome window before it closed")
    func formerWelcomeWindowStays() {
        let application = StubApplication()
        let window = StubWindow()
        let windowController = NSWindowController(window: window)
        application.presentation = .welcomeWindow(windowController)
        _ = application.controller.handleReopen()
        application.post(NSWindow.willCloseNotification, window)
        window.close()
        application.runLaterBlocks()

        application.presentation = .window(windowController)
        _ = application.controller.handleReopen()
        application.post(NSWindow.didBecomeMainNotification, StubWindow(isShown: true))
        #expect(window.isVisible)
    }

    // MARK: The last document

    @Test("closing the last document asks once, and does not activate the app")
    func lastDocumentClosed() {
        let application = StubApplication(declaresDocumentTypes: true)
        let welcomeWindow = StubWindow()
        application.presentation = .welcomeWindow(NSWindowController(window: welcomeWindow))
        let (firstDocument, firstWindow) = application.addDocument()
        let (secondDocument, secondWindow) = application.addDocument()
        application.post(NSWindow.didBecomeMainNotification, firstWindow)
        application.post(NSWindow.didBecomeMainNotification, secondWindow)

        application.close(firstDocument, firstWindow)
        #expect(application.askedReasons.isEmpty)

        application.close(secondDocument, secondWindow)
        application.post(NSWindow.willCloseNotification, StubWindow())
        application.runLaterBlocks()
        #expect(application.askedReasons == [.lastDocumentClosed])
        #expect(welcomeWindow.isVisible)
        #expect(!application.isActive)
    }

    @Test("closing the last document asks, though its window opened before the controller was made")
    func lastDocumentOlderThanTheController() {
        let application = StubApplication(declaresDocumentTypes: true)
        let (document, window) = application.addDocument()
        application.close(document, window)
        #expect(application.askedReasons == [.lastDocumentClosed])
    }

    @Test("closing the last document beside another primary window asks nothing")
    func lastDocumentBesideAnotherWindow() {
        let application = StubApplication(declaresDocumentTypes: true)
        let libraryWindow = StubWindow()
        application.windows = [libraryWindow]
        application.presentation = .window(NSWindowController(window: libraryWindow))
        _ = application.controller.handleReopen()

        let (document, documentWindow) = application.addDocument()
        application.post(NSWindow.didBecomeMainNotification, documentWindow)
        application.close(document, documentWindow)
        #expect(application.askedReasons == [.reopen])
    }

    @Test("a last document that closed while the app was hidden is asked about once it is unhidden")
    func lastDocumentClosedWhileHidden() {
        let application = StubApplication(declaresDocumentTypes: true)
        let (document, documentWindow) = application.addDocument()
        application.post(NSWindow.didBecomeMainNotification, documentWindow)

        application.isHidden = true
        application.close(document, documentWindow)
        #expect(application.askedReasons.isEmpty)

        application.isHidden = false
        application.post(NSApplication.didUnhideNotification, nil)
        application.runLaterBlocks()
        #expect(application.askedReasons == [.lastDocumentClosed])
    }

    @Test("what is shown for the last document does not activate the app, not even later and with a Dock icon")
    func lastDocumentClosedLater() {
        let application = StubApplication(declaresDocumentTypes: true)
        let (document, documentWindow) = application.addDocument()
        application.post(NSWindow.didBecomeMainNotification, documentWindow)
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.presentation = .later
        application.close(document, documentWindow)
        #expect(application.activationPolicies == [.regular, .accessory])
        application.isActive = false

        let window = StubWindow()
        window.didShow = { application.post(NSWindow.didBecomeMainNotification, window) }
        application.windows = [window]
        application.presentation = .window(NSWindowController(window: window))
        application.controller.resumePendingPresentation()
        #expect(window.isVisible)
        #expect(application.activationPolicies == [.regular, .accessory, .regular])
        #expect(!application.isActive)
        window.didShow = nil
    }

    @Test("the Dock icon stays for a custom window that shows a turn later, which does not activate the app either")
    func customWindowThatShowsLater() {
        let application = StubApplication()
        let (document, documentWindow) = application.addDocument()
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.post(NSWindow.didBecomeMainNotification, documentWindow)
        #expect(application.activationPolicies == [.regular])
        application.isActive = false

        let window = StubWindow()
        application.windows.append(window)
        application.presentation = .custom { [unowned application] in
            application.performLater { [unowned application] in
                window.place(isShown: true, isInDock: false)
                application.post(NSWindow.didBecomeMainNotification, window)
            }
        }
        application.close(document, documentWindow)
        #expect(window.isVisible)
        #expect(application.askedReasons == [.lastDocumentClosed])
        #expect(application.activationPolicies == [.regular])
        #expect(!application.isActive)

        application.post(NSWindow.willCloseNotification, window)
        window.close()
        application.runLaterBlocks()
        #expect(application.activationPolicies == [.regular, .accessory])
    }

    @Test("what is put off waits for the default run loop mode, which an app that terminates later never gets to")
    func putOffUntilTheDefaultMode() {
        _ = NSApplication.shared
        var didRun = false
        WindowLifecycleController.Environment.application.performLater { didRun = true }

        RunLoop.main.run(mode: .modalPanel, before: Date(timeIntervalSinceNow: 0.05))
        #expect(!didRun)
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        #expect(didRun)
    }

    @Test("closing a window asks nothing where there never was a document")
    func closingAWindowWithoutDocuments() {
        let application = StubApplication()
        application.post(NSWindow.didBecomeMainNotification, StubWindow(isShown: true))
        application.post(NSWindow.willCloseNotification, StubWindow())
        application.runLaterBlocks()
        #expect(application.askedReasons.isEmpty)
    }

    @Test("documents that close as the app terminates ask nothing")
    func terminating() {
        let application = StubApplication(declaresDocumentTypes: true)
        let (document, window) = application.addDocument()
        application.post(NSWindow.didBecomeMainNotification, window)
        application.post(NSApplication.willTerminateNotification, nil)

        application.close(document, window)
        #expect(application.askedReasons.isEmpty)
    }

    // MARK: The Dock icon

    @Test("the Dock icon comes with a primary window, and goes once the last one closed")
    func dockIconFollowsTheWindow() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.runLaterBlocks()
        #expect(application.activationPolicies.isEmpty)

        let window = StubWindow(isShown: true)
        application.windows = [window]
        application.post(NSWindow.didBecomeMainNotification, window)
        #expect(application.activationPolicies == [.regular])
        #expect(application.isActive)

        application.post(NSWindow.willCloseNotification, window)
        #expect(application.activationPolicies == [.regular])
        window.close()
        application.runLaterBlocks()
        #expect(application.activationPolicies == [.regular, .accessory])
    }

    @Test("the Dock icon is there before the window that opening the app again shows")
    func dockIconComesFirst() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.presentation = .custom {
            #expect(application.activationPolicies == [.regular])
        }
        #expect(application.controller.handleReopen() == false)
        #expect(application.activationPolicies == [.regular])
    }

    @Test("the Dock icon stays when another primary window opens as one closes")
    func dockIconStaysForTheNextWindow() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        let signInWindow = StubWindow(isShown: true)
        application.windows = [signInWindow]
        application.post(NSWindow.didBecomeMainNotification, signInWindow)

        application.post(NSWindow.willCloseNotification, signInWindow)
        signInWindow.close()
        application.post(NSWindow.didChangeOcclusionStateNotification, signInWindow)
        application.windows.append(StubWindow(isShown: true))
        application.runLaterBlocks()
        #expect(application.activationPolicies == [.regular])
    }

    @Test("the Dock icon stays while the window is miniaturized, and while the app is hidden")
    func dockIconStaysForMiniaturizedAndHidden() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        let window = StubWindow(isShown: true)
        application.windows = [window]
        application.post(NSWindow.didBecomeMainNotification, window)

        window.place(isShown: false, isInDock: true)
        application.post(NSWindow.didChangeOcclusionStateNotification, window)
        application.runLaterBlocks()
        #expect(application.activationPolicies == [.regular])

        application.isHidden = true
        window.place(isShown: false, isInDock: false)
        application.post(NSWindow.didChangeOcclusionStateNotification, window)
        application.runLaterBlocks()
        #expect(application.activationPolicies == [.regular])
    }

    @Test("the activation policy is left alone unless asked for")
    func activationPolicyLeftAlone() {
        let application = StubApplication()
        let window = StubWindow(isShown: true)
        application.windows = [window]
        application.post(NSWindow.didBecomeMainNotification, window)
        application.post(NSWindow.willCloseNotification, window)
        window.close()
        application.runLaterBlocks()
        application.presentation = .window(NSWindowController(window: StubWindow()))
        _ = application.controller.handleReopen()
        #expect(application.isActive)
        #expect(application.activationPolicies.isEmpty)
    }

    @Test("the Dock icon goes when the app is unhidden, after its last window closed while it was hidden")
    func dockIconAfterUnhiding() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        let window = StubWindow(isShown: true)
        application.windows = [window]
        application.post(NSWindow.didBecomeMainNotification, window)

        application.isHidden = true
        application.post(NSWindow.willCloseNotification, window)
        window.close()
        application.runLaterBlocks()
        #expect(application.activationPolicies == [.regular])

        application.isHidden = false
        application.post(NSApplication.didUnhideNotification, nil)
        application.runLaterBlocks()
        #expect(application.activationPolicies == [.regular, .accessory])
    }

    // MARK: The menu bar

    @Test("a menu bar app that is in front as it gets its Dock icon takes the menu bar too, once its window shows")
    func openingAMenuBarAppAgainTakesTheMenuBar() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.controller.automaticallyUpdatesActivationPolicy = true
        // The system brought it to the front as an app without a menu bar of its own.
        application.isFrontmost = true
        application.presentation = .custom {}
        _ = application.controller.handleReopen()
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 0)

        application.showOwnWindow()
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 1)

        application.showOwnWindow()
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 1)
    }

    @Test("a menu bar app in front takes the menu bar for a window it shows by itself")
    func showingAWindowTakesTheMenuBar() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.isFrontmost = true
        application.showOwnWindow()
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 1)
    }

    @Test("every time the Dock icon comes back the menu bar is looked after")
    func takingTheMenuBarAgain() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.isFrontmost = true
        application.showOwnWindow()
        application.runLaterBlocks()
        application.windows.forEach { window in
            application.post(NSWindow.willCloseNotification, window)
            window.close()
        }
        application.runLaterBlocks()
        #expect(application.activationPolicies.last == .accessory)

        application.ownsMenuBar = false
        application.showOwnWindow()
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 2)
    }

    @Test("an app that has the menu bar already does not take it again")
    func keepingTheMenuBar() {
        let application = StubApplication()
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.isFrontmost = true
        application.ownsMenuBar = true
        application.showOwnWindow()
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 0)
    }

    @Test("an app that is not in front does not take the menu bar, whether it was behind as it got its Dock icon or went there since")
    func leavingTheMenuBarToTheAppInFront() {
        let behind = StubApplication(launchesWithoutDockIcon: true)
        behind.controller.automaticallyUpdatesActivationPolicy = true
        behind.showOwnWindow()
        // The system gives it the menu bar as it comes to the front with its Dock icon.
        behind.isFrontmost = true
        behind.showOwnWindow()
        behind.runLaterBlocks()
        #expect(behind.menuBarRequestCount == 0)

        let left = StubApplication(launchesWithoutDockIcon: true)
        left.controller.automaticallyUpdatesActivationPolicy = true
        left.isFrontmost = true
        left.showOwnWindow()
        left.isFrontmost = false
        left.runLaterBlocks()
        #expect(left.menuBarRequestCount == 0)
    }

    @Test("an app in front that has the Dock icon follow its windows only while one is open takes the menu bar for it")
    func followingTheWindowsWhileOneIsOpen() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.isFrontmost = true
        application.showOwnWindow()
        application.runLaterBlocks()

        application.controller.automaticallyUpdatesActivationPolicy = true
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 1)
    }

    @Test("the menu bar waits for a window on the screen, without which the app would not get the front back")
    func takingTheMenuBarWaitsForAVisibleWindow() throws {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.isFrontmost = true
        application.showOwnWindow()
        let window = try #require(application.windows.first as? StubWindow)
        window.place(isShown: false, isInDock: true)
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 0)

        window.place(isShown: true, isInDock: false)
        application.post(NSWindow.didChangeOcclusionStateNotification, window)
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 1)
    }

    @Test("the menu bar waits until a hidden app is back")
    func takingTheMenuBarWaitsForAHiddenApp() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.isFrontmost = true
        application.showOwnWindow()
        application.isHidden = true
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 0)

        application.isHidden = false
        application.post(NSApplication.didUnhideNotification, nil)
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 1)
    }

    @Test("a window that closes at once leaves the menu bar where it was, and so does the next one of an app behind")
    func closingTheWindowBeforeTheMenuBarIsTaken() throws {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.controller.automaticallyUpdatesActivationPolicy = true
        application.isFrontmost = true
        application.showOwnWindow()
        let window = try #require(application.windows.first)
        application.post(NSWindow.willCloseNotification, window)
        window.close()
        application.runLaterBlocks()
        #expect(application.activationPolicies.last == .accessory)

        application.isFrontmost = false
        application.showOwnWindow()
        application.isFrontmost = true
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 0)
    }

    @Test("an app that leaves its activation policy alone leaves the menu bar alone")
    func leavingTheMenuBarAlone() {
        let application = StubApplication(launchesWithoutDockIcon: true)
        application.isFrontmost = true
        application.showOwnWindow()
        application.runLaterBlocks()
        #expect(application.menuBarRequestCount == 0)
    }

    // MARK: Primary windows

    @Test("without document types every titled window is primary, and no panel or borderless window")
    func primaryWindowsWithoutDocuments() {
        let application = StubApplication()
        application.presentation = .nothing
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)

        #expect(application.isPrimaryByDefault(StubWindow()))
        #expect(!application.isPrimaryByDefault(StubWindow(styleMask: .borderless)))
        #expect(!application.isPrimaryByDefault(panel))
    }

    @Test("with document types only a document's window is primary")
    func primaryWindowsWithDocuments() {
        let application = StubApplication(declaresDocumentTypes: true)
        let document = NSDocument()
        let documentWindow = StubWindow()
        document.addWindowController(NSWindowController(window: documentWindow))

        #expect(application.isPrimaryByDefault(documentWindow))
        #expect(!application.isPrimaryByDefault(StubWindow()))
    }

    @Test("a window the controller showed is primary, whatever the default says")
    func presentedWindowIsPrimary() {
        let application = StubApplication(declaresDocumentTypes: true)
        let window = StubWindow()
        application.windows = [window]
        application.presentation = .window(NSWindowController(window: window))
        _ = application.controller.handleReopen()

        #expect(application.controller.handleReopen())
        #expect(application.askedReasons == [.reopen])
    }

    @Test("a window made on the spot is let go once it closed")
    func releasesTheWindowController() {
        let application = StubApplication()
        let window = StubWindow()
        weak var windowController: NSWindowController?
        autoreleasepool {
            let madeOnTheSpot = NSWindowController(window: window)
            windowController = madeOnTheSpot
            application.presentation = .window(madeOnTheSpot)
            _ = application.controller.handleReopen()
            application.presentation = .nothing
        }
        autoreleasepool {
            application.post(NSWindow.willCloseNotification, window)
            window.close()
            application.runLaterBlocks()
        }
        #expect(windowController == nil)
    }
}

// MARK: - Stand-ins

/// The app and its delegate in one: what the controller sees of the app, and what it did to it.
@MainActor
private final class StubApplication: WindowLifecycleController.Delegate {
    var windows: [NSWindow] = []
    var isHidden = false
    var currentAppleEvent: NSAppleEventDescriptor?
    var presentation: WindowLifecycleController.Presentation = .nothing

    private(set) var askedReasons: [WindowLifecycleController.PresentationReason] = []
    var isActive = false
    enum Activation {
        /// The system decides, and turns down an app that was launched without a Dock icon.
        case cooperative
        case ignoringOtherApps
    }
    /// How the app was brought to the front, each time.
    private(set) var activations: [Activation] = []
    var isFrontmost = false
    var ownsMenuBar = false
    private(set) var menuBarRequestCount = 0
    /// Every activation policy the app was given, in order. It starts as a menu bar app.
    var activationPolicies: [NSApplication.ActivationPolicy] = []
    private(set) var openedDocumentCount = 0
    /// Whether opening an untitled document fails, which the app reports like any other failure.
    var failsToOpenUntitledDocument = false
    var customPresentationCount = 0

    private let declaresDocumentTypes: Bool
    private let launchesWithoutDockIcon: Bool

    private(set) lazy var controller: WindowLifecycleController = WindowLifecycleController(
        delegate: self,
        environment: WindowLifecycleController.Environment(
            windows: { [unowned self] in windows },
            isApplicationHidden: { [unowned self] in isHidden },
            isApplicationActive: { [unowned self] in isActive },
            currentAppleEvent: { [unowned self] in currentAppleEvent },
            declaresDocumentTypes: declaresDocumentTypes,
            launchesWithoutDockIcon: launchesWithoutDockIcon,
            activate: { [unowned self] ignoringOtherApps in
                isActive = true
                activations.append(ignoringOtherApps ? .ignoringOtherApps : .cooperative)
            },
            isFrontmostApplication: { [unowned self] in isFrontmost },
            ownsMenuBar: { [unowned self] in ownsMenuBar },
            takeMenuBar: { [unowned self] in
                menuBarRequestCount += 1
                ownsMenuBar = true
            },
            activationPolicy: { [unowned self] in activationPolicies.last ?? .accessory },
            setActivationPolicy: { [unowned self] in activationPolicies.append($0) },
            openUntitledDocument: { [unowned self] in
                openedDocumentCount += 1
                if failsToOpenUntitledDocument, openedDocumentCount < 5 {
                    controller.presentIfNeeded()
                }
            },
            performLater: { [unowned self] block in performLater(block) },
            notificationCenter: notificationCenter
        )
    )

    /// Its own, so that the windows of other tests are none of this app's.
    private let notificationCenter = NotificationCenter()
    private var laterBlocks: [@MainActor () -> Void] = []

    init(declaresDocumentTypes: Bool = false, launchesWithoutDockIcon: Bool = false) {
        self.declaresDocumentTypes = declaresDocumentTypes
        self.launchesWithoutDockIcon = launchesWithoutDockIcon
        // It follows the windows from the moment it is made.
        _ = controller
    }

    func post(_ name: Notification.Name, _ object: AnyObject?) {
        notificationCenter.post(name: name, object: object)
    }

    /// Shows a window the controller knows nothing of, as an app does by itself.
    func showOwnWindow() {
        let window = StubWindow(isShown: true)
        windows.append(window)
        post(NSWindow.didBecomeMainNotification, window)
        post(NSWindow.didChangeOcclusionStateNotification, window)
    }

    /// Says that something came to nothing, and lets the turn of the run loop end.
    func presentIfNeeded() {
        controller.presentIfNeeded()
        runLaterBlocks()
    }

    func performLater(_ block: @escaping @MainActor () -> Void) {
        laterBlocks.append(block)
    }

    /// Runs what was put off, and what that puts off in turn, until nothing is left.
    func runLaterBlocks() {
        while !laterBlocks.isEmpty {
            let blocks = laterBlocks
            laterBlocks = []
            blocks.forEach { $0() }
        }
    }

    func addDocument() -> (NSDocument, StubWindow) {
        let document = NSDocument()
        let window = StubWindow(isShown: true)
        document.addWindowController(NSWindowController(window: window))
        windows.append(window)
        return (document, window)
    }

    /// Closes a document the way AppKit does: the window says so while it still has its document.
    func close(_ document: NSDocument, _ window: StubWindow) {
        post(NSWindow.willCloseNotification, window)
        document.windowControllers.forEach(document.removeWindowController)
        window.close()
        runLaterBlocks()
    }

    func windowLifecycleController(
        _ controller: WindowLifecycleController,
        presentationFor reason: WindowLifecycleController.PresentationReason
    ) -> WindowLifecycleController.Presentation {
        askedReasons.append(reason)
        return presentation
    }

    /// What the protocol's default implementation answers.
    func isPrimaryByDefault(_ window: NSWindow) -> Bool {
        windowLifecycleController(controller, isPrimaryWindow: window)
    }
}

/// A window that stays off screen and says it is where it was put.
private final class StubWindow: NSWindow {
    private var isShown: Bool
    private var isInDock: Bool

    init(isShown: Bool = false, isInDock: Bool = false, styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]) {
        self.isShown = isShown
        self.isInDock = isInDock
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: styleMask, backing: .buffered, defer: true)
        isReleasedWhenClosed = false
    }

    func place(isShown: Bool, isInDock: Bool) {
        self.isShown = isShown
        self.isInDock = isInDock
    }

    override var isVisible: Bool { isShown }
    override var isMiniaturized: Bool { isInDock }

    /// Called as the window shows, before the method that shows it returns.
    var didShow: (() -> Void)?

    override func makeKeyAndOrderFront(_ sender: Any?) {
        isShown = true
        didShow?()
    }

    override func orderFront(_ sender: Any?) {
        isShown = true
        didShow?()
    }

    override func deminiaturize(_ sender: Any?) {
        isInDock = false
        isShown = true
    }

    override func close() { isShown = false }
}

#endif
