import AppKit

/// An idle virtual display is slow to show a lone cursor, but fine while something on it is
/// redrawing. This redraws an invisible dot there while the mouse moves, and rests otherwise.
@MainActor
final class CursorSmoother {
    private let displayID: CGDirectDisplayID
    private let interval: Double
    private let window: NSWindow
    private var monitors: [Any] = []
    private var timer: Timer?
    private var lastMove = 0.0
    private var flip = false

    var isRunning: Bool { timer != nil }

    init(displayID: CGDirectDisplayID, hz: Double) {
        self.displayID = displayID
        interval = 1 / hz
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 2, height: 2),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.sharingType = .none
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.contentView?.wantsLayer = true

        // Starts on movement anywhere, so the monitor is ready before the cursor reaches it.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] e in self?.mouseMoved(); return e }) {
            monitors.append(m)
        }
    }

    func mouseMoved() {
        lastMove = ProcessInfo.processInfo.systemUptime
        guard timer == nil, let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }) else { return }
        window.setFrameOrigin(screen.frame.origin)
        window.orderFrontRegardless()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        if ProcessInfo.processInfo.systemUptime - lastMove > 2 { return rest() }
        flip.toggle()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.contentView?.layer?.backgroundColor = NSColor(white: flip ? 0 : 0.5, alpha: 0.01).cgColor
        CATransaction.commit()
    }

    private func rest() {
        timer?.invalidate()
        timer = nil
        window.orderOut(nil)
    }

    func stop() {
        rest()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}
