import AppKit
import IOKit.ps
import Network
import TokenMonitorServices

/// Wake, network and power signals for the scheduler. AppKit-bound, so it lives in the app.
@MainActor
final class SystemEvents {
    var onEvent: (SystemEvent) -> Void = { _ in }
    private(set) var onBatteryOrLowPower = false
    private let pathMonitor = NWPathMonitor()
    private var observers: [NSObjectProtocol] = []
    private var powerSource: CFRunLoopSource?
    /// Starts true, matching `UsageStore.networkReachable`: the monitor's first callback emits
    /// `.networkDown` only if the path is actually unsatisfied, so first launch is never offline-blocked.
    private var lastPathSatisfied = true

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // 3 s after wake, so Wi-Fi has a chance to come back first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { self?.onEvent(.wake) } }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.powerChanged() }
        })
        startPowerWatch()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.pathChanged(satisfied) } }
        }
        pathMonitor.start(queue: DispatchQueue.global(qos: .utility))
        refreshPower()
    }

    func stop() {
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        powerSource = nil
        pathMonitor.cancel()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }

    private func pathChanged(_ satisfied: Bool) {
        guard satisfied != lastPathSatisfied else { return }
        lastPathSatisfied = satisfied
        onEvent(satisfied ? .networkUp : .networkDown)
    }

    /// Plugging in or unplugging posts an IOPS notification (Low Power Mode has its own); either
    /// way the scheduler re-plans when the answer actually changed (D-08).
    private func startPowerWatch() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let events = Unmanaged<SystemEvents>.fromOpaque(context)
            MainActor.assumeIsolated { events.takeUnretainedValue().powerChanged() }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else { return }
        powerSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func powerChanged() {
        let before = onBatteryOrLowPower
        refreshPower()
        if onBatteryOrLowPower != before { onEvent(.settingsChanged) }
    }

    func refreshPower() {
        onBatteryOrLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled || Self.onBattery()
    }

    static func onBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMBatteryPowerKey
    }
}
