import ApplicationServices
import Foundation

/// A redraw hint only. The caller still observes the window once and never retries the input.
final class AXRedrawObserver {
    static let maximumWait: TimeInterval = 0.15
    private let observer: AXObserver
    private let window: AXUIElement
    private var changed = false

    init?(_ snapshot: AppSnapshot) {
        guard snapshot.mode == .accessibility, snapshot.observation.includeAX,
              !snapshot.observation.includeScreenshot, let window = snapshot.windowElement else { return nil }
        self.window = window
        var observer: AXObserver?
        let status = AXObserverCreate(snapshot.app.pid, { _, element, _, context in
            guard let context else { return }
            Unmanaged<AXRedrawObserver>.fromOpaque(context).takeUnretainedValue().receive(element)
        }, &observer)
        guard status == .success, let observer else { return nil }
        self.observer = observer
        let app = AXUIElementCreateApplication(snapshot.app.pid)
        AXUIElementSetMessagingTimeout(app, 0.005)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let names = [kAXValueChangedNotification, kAXTitleChangedNotification,
                     kAXSelectedChildrenChangedNotification, kAXSelectedRowsChangedNotification]
        var registered = false
        for name in names {
            if AXObserverAddNotification(observer, app, name as CFString, context) == .success { registered = true }
        }
        guard registered else { return nil }
    }

    private func receive(_ element: AXUIElement) {
        guard !changed else { return }
        if CFEqual(element, window) { changed = true; return }
        // App-level notifications include other windows. Read only the sender's owner.
        AXUIElementSetMessagingTimeout(element, 0.005)
        defer { AXUIElementSetMessagingTimeout(element, 0) }
        var owner: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &owner) == .success,
           let owner, CFEqual(owner, window) { changed = true }
    }

    static func wait(_ hint: AXRedrawObserver?, cancellation: SDKCancellation) {
        guard let hint else {
            waitForQuiet(cancellation: cancellation) { interval in
                Thread.sleep(forTimeInterval: interval)
                return false
            }
            return
        }
        // Only this private run loop mode can invoke the unretained callback during this synchronous scope.
        let mode = CFRunLoopMode(rawValue: "cherry.computer-use.ax-redraw" as CFString)
        let loop = CFRunLoopGetCurrent()
        let source = AXObserverGetRunLoopSource(hint.observer)
        CFRunLoopAddSource(loop, source, mode)
        defer { CFRunLoopRemoveSource(loop, source, mode) }
        waitForQuiet(cancellation: cancellation) { interval in
            hint.changed = false
            if CFRunLoopRunInMode(mode, interval, true) == .finished {
                Thread.sleep(forTimeInterval: interval)
            }
            return hint.changed
        }
    }

    // Allow a short burst of changes to finish. Silence alone is not evidence of an update.
    static func waitForQuiet(cancellation: SDKCancellation,
                             now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                             nextChange: (TimeInterval) -> Bool) {
        let deadline = now() + maximumWait
        var until = deadline
        while !cancellation.isCancelled {
            let remaining = until - now()
            guard remaining > 0 else { return }
            if nextChange(min(remaining, 0.015)) {
                until = min(deadline, now() + 0.035)
            }
        }
    }
}
