#if Settings && (os(macOS) || os(iOS) || os(visionOS))

import SwiftUI
import UIFoundationSettings

/// A ready-made row that lets the person turn iCloud synchronization of
/// `Model`'s settings on or off, on this device.
///
/// Put it in a section of any settings page:
///
/// ```swift
/// Section("iCloud") {
///     SettingsCloudSynchronizationToggle(for: Settings.self)
/// }
/// ```
///
/// That, and marking branches `@CloudSynchronized`, is all an app does.
/// Whether settings leave the device is the person's decision: the store
/// remembers it per device, and nothing else turns synchronization on. Turning
/// it on replaces this device's synchronized branches with the values already
/// in iCloud, as the row's description says.
///
/// The row is dimmed and off while the store cannot synchronize — configured
/// with `cloudSynchronization: .disabled`, or with no branch marked; the
/// latter is logged as a fault when the row appears. It is not dimmed on a
/// device signed out of iCloud: nothing public tells whether key-value
/// storage can sync, and turning it on there is harmless — the values wait on
/// the device until someone signs in.
///
/// To make the row searchable, add ``SettingsSearchItem/cloudSynchronization``
/// to its page's `searchItems { }`; the row marks itself as that item's target.
@available(macOS 14.0, iOS 17.0, macCatalyst 17.0, visionOS 1.0, *)
public struct SettingsCloudSynchronizationToggle<Model: PersistentSettings>: View {
    public init(for modelType: Model.Type) {}

    public var body: some View {
        Toggle(isOn: isOn) {
            Text("Sync with iCloud", bundle: #bundle, comment: "Title of the settings toggle that turns iCloud synchronization on.")
            Text("Keeps these settings the same on your devices signed in to iCloud. Turning it on replaces them with the ones there.", bundle: #bundle, comment: "Description under the settings toggle that turns iCloud synchronization on.")
        }
        .disabled(isDisabled)
        .settingsSearchTarget(SettingsSearchItem.cloudSynchronization.id)
        .onAppear(perform: handleAppear)
    }

    /// The store's choice for this device; writing it starts or stops
    /// synchronization.
    var isOn: Binding<Bool> {
        @Bindable var store = Model.store
        return $store.isCloudSynchronizationEnabled
    }

    var isDisabled: Bool {
        !Model.store.isCloudSynchronizationAvailable
    }

    /// Reports a store that offers synchronization but marks no branch: the
    /// row is shown, so the app wants synchronization, and it can never turn on.
    func handleAppear() {
        Model.store.reportUnavailableCloudSynchronizationIfNeeded()
    }
}

#endif
