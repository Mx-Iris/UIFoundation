#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Owns one or more `NSEvent` monitors and removes them automatically when invalidated or
/// deallocated.
public final class EventMonitor {
    private var monitors: [Any] = []

    public init() {}

    /// Installs a global event monitor and retains its token until ``invalidate()`` or `deinit`.
    public func addGlobalMonitorForEvents(
        matching mask: NSEvent.EventTypeMask,
        handler block: @escaping (NSEvent) -> Void
    ) {
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: block) {
            monitors.append(monitor)
        }
    }

    /// Installs a local event monitor and retains its token until ``invalidate()`` or `deinit`.
    public func addLocalMonitorForEvents(
        matching mask: NSEvent.EventTypeMask,
        handler block: @escaping (NSEvent) -> NSEvent?
    ) {
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: block) {
            monitors.append(monitor)
        }
    }

    /// Removes all installed event monitors immediately. Safe to call more than once.
    public func invalidate() {
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors.removeAll()
    }

    deinit {
        invalidate()
    }
}

#endif
