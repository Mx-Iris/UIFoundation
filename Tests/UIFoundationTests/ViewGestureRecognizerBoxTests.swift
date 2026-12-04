#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import Testing
import UIFoundationToolbox

@Suite("NSView.box.addGestureRecognizer(for:action:)")
@MainActor
struct ViewGestureRecognizerBoxTests {
    @Test("the action runs when the recognizer fires")
    func actionRunsWhenTheRecognizerFires() throws {
        let view = NSView()
        var firedRecognizers: [NSClickGestureRecognizer] = []
        view.box.addGestureRecognizer(for: ClickGestureRecognizerConfiguration()) { firedRecognizers.append($0) }
        let recognizer = try #require(view.gestureRecognizers.last as? NSClickGestureRecognizer)

        _ = (recognizer.target as? NSObject)?.perform(recognizer.action, with: recognizer)

        #expect(firedRecognizers.count == 1)
        #expect(firedRecognizers.first === recognizer)
    }

    @Test("removing the recognizer releases its action")
    func removingTheRecognizerReleasesItsAction() throws {
        let view = NSView()
        weak var weakCapturedObject: NSObject?
        try autoreleasepool {
            let capturedObject = NSObject()
            weakCapturedObject = capturedObject
            view.box.addGestureRecognizer(for: ClickGestureRecognizerConfiguration()) { [capturedObject] _ in
                _ = capturedObject
            }
            let recognizer = try #require(view.gestureRecognizers.last)
            view.removeGestureRecognizer(recognizer)
        }

        // The view kept every action in a list of its own that nothing ever
        // emptied, so an action — and whatever it captured, often the view or
        // its controller — lived as long as the view, removed or not.
        #expect(weakCapturedObject == nil, "the removed recognizer's action is still alive")
    }

    @Test("the recognizer is returned, so it can be removed later")
    func recognizerIsReturned() {
        let view = NSView()
        let recognizer = view.box.addGestureRecognizer(for: ClickGestureRecognizerConfiguration()) { _ in }

        #expect(view.gestureRecognizers.contains(recognizer))
    }
}

#endif
