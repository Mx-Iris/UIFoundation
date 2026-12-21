#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit

/// Owns one or more `NSEvent` monitors and removes them automatically when invalidated or
/// deallocated.
public final class EventMonitor {
    private let installGlobalMonitor: (NSEvent.EventTypeMask, @escaping (NSEvent) -> Void) -> Any?
    private let installLocalMonitor: (NSEvent.EventTypeMask, @escaping (NSEvent) -> NSEvent?) -> Any?
    private let removeMonitor: (Any) -> Void
    private var monitors: [Any] = []

    package var activeMonitorCount: Int { monitors.count }

    public convenience init() {
        self.init(
            installGlobalMonitor: { NSEvent.addGlobalMonitorForEvents(matching: $0, handler: $1) },
            installLocalMonitor: { NSEvent.addLocalMonitorForEvents(matching: $0, handler: $1) },
            removeMonitor: { NSEvent.removeMonitor($0) }
        )
    }

    package init(
        installGlobalMonitor: @escaping (NSEvent.EventTypeMask, @escaping (NSEvent) -> Void) -> Any?,
        installLocalMonitor: @escaping (NSEvent.EventTypeMask, @escaping (NSEvent) -> NSEvent?) -> Any?,
        removeMonitor: @escaping (Any) -> Void
    ) {
        self.installGlobalMonitor = installGlobalMonitor
        self.installLocalMonitor = installLocalMonitor
        self.removeMonitor = removeMonitor
    }

    /// Installs a global event monitor and retains its token until ``invalidate()`` or `deinit`.
    public func addGlobalMonitorForEvents(
        matching mask: NSEvent.EventTypeMask,
        handler block: @escaping (NSEvent) -> Void
    ) {
        if let monitor = installGlobalMonitor(mask, block) {
            monitors.append(monitor)
        }
    }

    /// Installs a local event monitor and retains its token until ``invalidate()`` or `deinit`.
    public func addLocalMonitorForEvents(
        matching mask: NSEvent.EventTypeMask,
        handler block: @escaping (NSEvent) -> NSEvent?
    ) {
        if let monitor = installLocalMonitor(mask, block) {
            monitors.append(monitor)
        }
    }

    /// Removes all installed event monitors immediately. Safe to call more than once.
    public func invalidate() {
        for monitor in monitors {
            removeMonitor(monitor)
        }
        monitors.removeAll()
    }

    deinit {
        invalidate()
    }
}

#endif
