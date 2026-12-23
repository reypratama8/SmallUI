import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = DisplayController()
    private var panel: StatusPanel!
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private var watch: AnyCancellable?

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        watch = controller.$status.sink { [weak self] status in
            let (symbol, color, label) = Self.icon(for: status)
            self?.statusItem.button?.image = Self.menuIcon(symbol: symbol, color: color, label: label)
            self?.statusItem.button?.toolTip = label
        }
        panel = StatusPanel { [unowned self] height in
            AnyView(PanelView(c: controller, openFull: { [weak self] in
                self?.panel.dismiss()
                self?.showWindow()
            }, height: height)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.15))))
        }
        panel.onVisibilityChange = { [weak self] open in
            (self?.statusItem.button as? NSButton)?.highlight(open)
        }
        registerShortcut()
    }

    /// Two displays when on, one when off. Green: running. Yellow: on but not running. Off: the
    /// menu bar's own colour (white in dark mode, black in light mode).
    private static func icon(for status: DisplayController.Status) -> (symbol: String, color: NSColor?, label: String) {
        switch status {
        case .on: return ("display.2", .systemGreen, "Small UI, on")
        case .working: return ("display.2", .systemYellow, "Small UI, changing the display")
        case .noMonitor: return ("display.2", .systemYellow, "Small UI, on, waiting for a monitor")
        case .tooLarge: return ("display.2", .systemYellow, "Small UI, on, but the monitor is bigger than Full HD")
        case .off: return ("display", nil, "Small UI, off")
        case .failed: return ("display", nil, "Small UI, could not start")
        }
    }

    private static func menuIcon(symbol: String, color: NSColor?, label: String) -> NSImage? {
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: label) else { return nil }
        guard let color else {
            base.isTemplate = true       // Follows the menu bar: white in dark mode, black in light mode.
            return base
        }
        let colored = base.withSymbolConfiguration(NSImage.SymbolConfiguration(hierarchicalColor: color))
        colored?.isTemplate = false
        return colored
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard controller.needsTimeToQuit else { return .terminateNow }
        Task {
            await controller.shutDown()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ note: Notification) { controller.shutDownNow() }

    @objc private func statusClicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true { return showMenu() }
        panel.toggle(near: NSEvent.mouseLocation)
    }

    /// Right-click: the usual way to find Quit.
    private func showMenu() {
        panel.dismiss()
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: AppInfo.versionText, action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        for (title, action, on) in [("Open Small UI", #selector(openWindow), false),
                                    ("Fit more on the monitor", #selector(toggleFit), controller.enabled)] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Small UI", action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openWindow() { showWindow() }
    @objc private func toggleFit() { controller.enabled.toggle() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    private func showWindow() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: PanelView(c: controller)))
            w.title = "Small UI"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Control-Option-Command-0 works without any permission and even if the monitor is unreadable.
    private func registerShortcut() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ctx in
            let me = Unmanaged<AppDelegate>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { me.controller.enabled.toggle() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_0), UInt32(controlKey | optionKey | cmdKey),
                            EventHotKeyID(signature: 0x534D_5549, id: 1), GetApplicationEventTarget(), 0, &ref)
    }
}
