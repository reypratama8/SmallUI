import AppKit
import CoreGraphics
import IOKit.pwr_mgt
import ServiceManagement

struct Monitor: Identifiable, Equatable {
    let id: String              // Stable across reconnects, unlike displayID.
    var displayID: CGDirectDisplayID
    var name: String
    var width: Int
    var height: Int
    var hz: Double
}

/// Owns the virtual display. Every change goes through `request()`, which compares what
/// the user wants with what macOS reports and fixes the difference, one pass at a time.
@MainActor
final class DisplayController: ObservableObject {
    enum Status: Equatable {
        case off, noMonitor, working, tooLarge
        case on(width: Int, height: Int, sharp: Bool)
        case failed(String)
    }

    private struct Config: Equatable { var monitorID: String; var sixths: Int; var sharp: Bool; var refresh: Int }
    private struct Active {
        var config: Config
        var choice: String          // The monitorID setting when this started.
        var display: AnyObject      // Releasing this removes the virtual display.
        var virtualID: CGDirectDisplayID
        var origin: CGPoint         // Where the user placed it, kept up to date while healthy.
        var width: Int, height: Int, sharp: Bool
    }

    static let vendor: UInt32 = 0x5355
    /// Desktop size in sixths of the monitor's own size: 8/6 of 1920 is 2560.
    static let sizes = [6, 7, 8, 9, 10, 12]

    @Published private(set) var monitors: [Monitor] = []
    @Published private(set) var status: Status = .off
    @Published private(set) var loginError: String?
    @Published private(set) var accessGranted = WindowMemory.allowed

    @Published var enabled: Bool { didSet { save(enabled, "enabled"); userChanged() } }
    @Published var sixths: Int { didSet { save(sixths, "sixths"); userChanged() } }
    @Published var sharp: Bool { didSet { save(sharp, "sharp"); userChanged() } }
    /// Refresh rate of the virtual screen in Hz, or 0 to match the monitor.
    static let refreshChoices = [30, 50, 60, 0]
    @Published var refresh: Int { didSet { save(refresh, "refresh"); userChanged() } }
    @Published var monitorID: String { didSet { save(monitorID, "monitorID"); userChanged() } }
    @Published var brightness: Double { didSet { save(brightness, "brightness"); applyColor() } }
    @Published var warmth: Double { didSet { save(warmth, "warmth"); applyColor() } }
    @Published var smoothCursor: Bool { didSet { save(smoothCursor, "smoothCursor"); updateSmoother() } }
    @Published var rememberWindows: Bool { didSet { save(rememberWindows, "rememberWindows"); askForAccess() } }
    @Published var keepAwake: Bool { didSet { save(keepAwake, "keepAwake"); updateAwake() } }
    /// Turn Small UI on by itself when a second monitor is connected while the app is running.
    @Published var autoEnable: Bool { didSet { save(autoEnable, "autoEnable") } }

    private let defaults = UserDefaults.standard
    private var active: Active?
    private(set) var smoother: CursorSmoother?
    private var pending = false, busy = false
    private var recentStarts: [Date] = []
    private var disturbedSince: Date?
    /// Windows to return to the monitor: ones that had no monitor to go back to, and ones left
    /// on the main screen when the app quit. Kept on disk, so they survive a restart.
    private var orphaned: [CarriedWindow] = [] {
        didSet {
            let data = try? JSONEncoder().encode(orphaned)
            defaults.set(data.flatMap(Vault.seal), forKey: "keptWindowsSealed")
        }
    }
    private var terminating = false
    private var recheck: Task<Void, Never>?
    private var baseline: (id: CGDirectDisplayID, r: [Float], g: [Float], b: [Float])?
    private var awakeAssertion: IOPMAssertionID = 0

    init() {
        defaults.register(defaults: ["sixths": 8, "sharp": false, "brightness": 1.0, "smoothCursor": true, "rememberWindows": true, "autoEnable": true, "refresh": 60])
        enabled = defaults.bool(forKey: "enabled")
        let saved = defaults.integer(forKey: "sixths")
        sixths = Self.sizes.contains(saved) ? saved : 8
        sharp = defaults.bool(forKey: "sharp")
        let savedRefresh = defaults.integer(forKey: "refresh")
        refresh = Self.refreshChoices.contains(savedRefresh) ? savedRefresh : 60
        monitorID = defaults.string(forKey: "monitorID") ?? ""
        brightness = min(1, max(0.3, defaults.double(forKey: "brightness")))
        warmth = min(1, max(0, defaults.double(forKey: "warmth")))
        smoothCursor = defaults.bool(forKey: "smoothCursor")
        keepAwake = defaults.bool(forKey: "keepAwake")
        autoEnable = defaults.bool(forKey: "autoEnable")
        rememberWindows = defaults.bool(forKey: "rememberWindows")
        orphaned = defaults.data(forKey: "keptWindowsSealed").flatMap(Vault.open)
            .flatMap { try? JSONDecoder().decode([CarriedWindow].self, from: $0) } ?? []
        defaults.removeObject(forKey: "keptWindows")        // Older builds stored this unencrypted.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccess() }
        }
        // macOS posts this when an Accessibility switch changes, just before the new answer is readable.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                for _ in 0..<3 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    self?.refreshAccess()
                }
            }
        }

        CGDisplayRegisterReconfigurationCallback({ _, flags, ctx in
            guard !flags.contains(.beginConfigurationFlag), let ctx else { return }
            let me = Unmanaged<DisplayController>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async { me.request() }
        }, Unmanaged.passUnretained(self).toOpaque())
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.request() }
        }
        request()
    }

    var selected: Monitor? { monitors.first { $0.id == monitorID } ?? monitors.first }

    /// Small UI only works on monitors of Full HD or smaller. Larger ones are already sharp.
    static func supported(_ m: Monitor) -> Bool { max(m.width, m.height) <= 1920 && min(m.width, m.height) <= 1080 }

    func size(of monitor: Monitor, sixths: Int) -> (width: Int, height: Int) {
        ((monitor.width * sixths / 6) & ~1, (monitor.height * sixths / 6) & ~1)
    }

    // MARK: Keeping the displays as requested

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }

    private func userChanged() {
        recentStarts = []
        request()
    }

    func request() {
        guard !terminating else { return }
        pending = true
        guard !busy else { return }
        busy = true
        Task {
            while pending {
                await sleep(0.5)        // Let a burst of changes settle.
                pending = false
                await pass()
            }
            busy = false
        }
    }

    private var wanted: Config? {
        guard enabled, let m = selected, Self.supported(m) else { return nil }
        return Config(monitorID: m.id, sixths: sixths, sharp: sharp, refresh: refresh)
    }

    private func pass() async {
        // Asleep, macOS reports mirroring as off and then restores it. Acting on that would
        // remove the virtual display and push its windows to another screen. Waking asks again.
        // Only our own screen: the built-in screen may be asleep (lid closed) while a monitor is used.
        if let virtualID = active?.virtualID, CGDisplayIsAsleep(virtualID) != 0 {
            disturbedSince = nil
            return
        }
        refreshMonitors()
        if let a = active, keep(a) { return }
        disturbedSince = nil
        // Every change of the monitor's desktop sends its windows to the main screen. Note where
        // they are now, and put them at the same spots on the next desktop.
        var carry: [CarriedWindow]?
        if let virtualID = active?.virtualID {      // Not `a`: holding it would keep the display alive.
            status = .working
            carry = await capture(CGDisplayBounds(virtualID))
            stop()
            await waitForNative()
        }
        guard let want = wanted, let m = selected else {
            if case .failed = status, !enabled {} else if let m = selected, enabled, !Self.supported(m) {
                status = .tooLarge
            } else { status = enabled ? .noMonitor : .off }
            finish()
            if let carry { await giveBack(carry) }
            return
        }
        if carry == nil {
            carry = await capture(CGDisplayBounds(m.displayID))
            carry! += orphaned.filter { o in !carry!.contains { $0.app == o.app && $0.title == o.title } }
            orphaned = []
        }
        guard allowChange() else { return fail(Self.contested) }
        status = .working
        let (w, h) = size(of: m, sixths: want.sixths)
        // Very large sharp pictures are beyond what the graphics chip can drive.
        let trySharp = want.sharp && w * 2 <= 7680
        var started = await start(want, m, w, h, sharp: trySharp)
        if !started && trySharp { started = await start(want, m, w, h, sharp: false) }
        guard started else {
            fail("This Mac could not create a \(w) × \(h) desktop. Try a smaller size.")
            return await giveBack(carry ?? [])
        }
        status = .on(width: w, height: h, sharp: active?.sharp ?? false)
        finish()
        await sleep(1.5)
        await place(carry ?? [], onlyIfOutside: false) { [weak self] in self?.virtualTarget() }
        later(carry ?? []) { [weak self] in self?.virtualTarget() }
    }

    /// True while the running virtual display should stay, including short disturbances such as
    /// a monitor that is slow to wake. Keeping it keeps the windows on it in place.
    private func keep(_ a: Active) -> Bool {
        guard enabled, a.config.sixths == sixths, a.config.sharp == sharp, a.config.refresh == refresh, a.choice == monitorID,
              Self.online().contains(a.virtualID) else { return false }
        let monitor = monitors.first { $0.id == a.config.monitorID }
        if let monitor, CGDisplayMirrorsDisplay(monitor.displayID) == a.virtualID {
            disturbedSince = nil
            active?.origin = CGDisplayBounds(a.virtualID).origin
            status = .on(width: a.width, height: a.height, sharp: a.sharp)
            finish()
            return true
        }
        let since = disturbedSince ?? Date()
        disturbedSince = since
        let elapsed = -since.timeIntervalSinceNow
        guard elapsed < 15 else { return false }
        // macOS usually reconnects the two by itself. Step in only if it has not.
        if let monitor, elapsed > 3 {
            guard allowChange() else {
                fail(Self.contested)
                return true
            }
            _ = mirror(monitor.displayID, to: a.virtualID, at: a.origin)
        }
        status = .working
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { self?.request() }
        }
        return true
    }

    private static let contested = "Something else keeps changing the monitor, so Small UI turned itself off."

    /// If something keeps undoing the change, stop instead of flickering forever.
    private func allowChange() -> Bool {
        recentStarts = recentStarts.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
        return recentStarts.count <= 3
    }

    private func mirror(_ monitor: CGDirectDisplayID, to virtual: CGDirectDisplayID, at origin: CGPoint?) -> Bool {
        var c: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&c) == .success else { return false }
        if let origin { CGConfigureDisplayOrigin(c, virtual, Int32(origin.x), Int32(origin.y)) }
        guard CGConfigureDisplayMirrorOfDisplay(c, monitor, virtual) == .success else {
            CGCancelDisplayConfiguration(c)
            return false
        }
        // forSession, not forAppOnly: macOS resets app-only changes whenever a display sleeps,
        // which un-mirrors the monitor and shuffles the windows on it.
        return CGCompleteDisplayConfiguration(c, .forSession) == .success
    }

    private func fail(_ message: String) {
        status = .failed(message)
        enabled = false
        finish()
    }

    private func start(_ config: Config, _ m: Monitor, _ w: Int, _ h: Int, sharp: Bool) async -> Bool {
        let origin = CGDisplayBounds(m.displayID).origin
        var vid: CGDirectDisplayID = 0
        guard let display = SUCreateVirtualDisplay(UInt32(w), UInt32(h), sharp, hz(of: m),
                                                   CGDisplayScreenSize(m.displayID), Self.vendor, &vid)
        else { return false }
        for _ in 0..<50 where !Self.online().contains(vid) { await sleep(0.1) }
        guard Self.online().contains(vid), Self.online().contains(m.displayID) else { return false }

        guard mirror(m.displayID, to: vid, at: origin) else { return false }
        active = Active(config: config, choice: monitorID, display: display as AnyObject, virtualID: vid, origin: origin,
                        width: w, height: h, sharp: sharp)
        updateSmoother()
        return true
    }

    /// The refresh rate the virtual screen runs at.
    func hz(of monitor: Monitor) -> Double { refresh == 0 ? monitor.hz : Double(refresh) }

    private func stop() {
        guard active != nil else { return }
        CGRestorePermanentDisplayConfiguration()
        active = nil
        updateSmoother()
    }

    private func updateSmoother() {
        smoother?.stop()
        smoother = nil
        if smoothCursor, let a = active { smoother = CursorSmoother(displayID: a.virtualID, hz: selected.map(hz(of:)) ?? 60) }
    }

    // MARK: Windows

    private func refreshAccess() {
        let now = WindowMemory.allowed
        if accessGranted != now { accessGranted = now }
    }

    private func askForAccess() {
        refreshAccess()
        guard rememberWindows, !accessGranted, !defaults.bool(forKey: "askedAccess") else { return }
        defaults.set(true, forKey: "askedAccess")
        WindowMemory.requestAccess()
    }

    private var canCarry: Bool {
        askForAccess()
        return rememberWindows && accessGranted
    }

    private func capture(_ bounds: CGRect) async -> [CarriedWindow] {
        guard canCarry else { return [] }
        return await Task.detached(priority: .userInitiated) { WindowMemory.capture(on: bounds) }.value
    }

    private func place(_ windows: [CarriedWindow], onlyIfOutside: Bool, on display: () -> CGDirectDisplayID?) async {
        guard !windows.isEmpty, canCarry, let id = display(), Self.online().contains(id), CGDisplayIsActive(id) != 0 else { return }
        let bounds = CGDisplayBounds(id)
        _ = await Task.detached(priority: .userInitiated) {
            WindowMemory.place(windows, onto: bounds, onlyIfOutside: onlyIfOutside)
        }.value
    }

    /// Apps can move their windows again a moment after the change, so look once more.
    private func later(_ windows: [CarriedWindow], on display: @escaping () -> CGDirectDisplayID?) {
        guard !windows.isEmpty else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await self?.place(windows, onlyIfOutside: true, on: display)
        }
    }

    /// After the virtual display is released, macOS takes a moment to hand the monitor back, and
    /// moves windows a moment after that.
    private func waitForNative() async {
        for _ in 0..<32 {
            let ids = Self.online()
            if !ids.contains(where: { CGDisplayVendorNumber($0) == Self.vendor }),
               !ids.contains(where: { CGDisplayMirrorsDisplay($0) != 0 }) { break }
            await sleep(0.25)
        }
        await sleep(1.0)
        refreshMonitors()
    }

    /// The virtual display, but only once the monitor shows it. Before that it is on no screen,
    /// and a window moved there would be out of sight.
    private func virtualTarget() -> CGDirectDisplayID? {
        guard let a = active, let m = selected, CGDisplayMirrorsDisplay(m.displayID) == a.virtualID else { return nil }
        return a.virtualID
    }

    private func nativeDisplay() -> CGDirectDisplayID? {
        guard let m = selected, CGDisplayMirrorsDisplay(m.displayID) == 0 else { return nil }
        return m.displayID
    }

    /// The virtual display is gone: put the windows on the monitor's own desktop, or keep them
    /// for when the monitor is back.
    private func giveBack(_ windows: [CarriedWindow]) async {
        guard !windows.isEmpty else { return }
        guard nativeDisplay() != nil else { orphaned = windows; return }
        await place(windows, onlyIfOutside: false) { [weak self] in self?.nativeDisplay() }
        later(windows) { [weak self] in self?.nativeDisplay() }
    }

    /// True if quitting has windows to carry, which takes a few seconds.
    var needsTimeToQuit: Bool { active != nil && rememberWindows && WindowMemory.allowed }

    /// Quitting: the monitor goes back to its own desktop, and the windows go with it.
    func shutDown() async {
        terminating = true
        guard let virtualID = active?.virtualID, canCarry else { return shutDownNow() }
        let carry = await capture(CGDisplayBounds(virtualID))
        orphaned = carry        // Kept on disk: macOS can still move them, so the next start brings them back.
        shutDownNow()
        await waitForNative()
        await place(carry, onlyIfOutside: false) { [weak self] in self?.nativeDisplay() }
        // macOS can move windows off a display it is removing a moment later, so look again.
        await sleep(1.0)
        await place(carry, onlyIfOutside: true) { [weak self] in self?.nativeDisplay() }
        await sleep(3.0)
        await place(carry, onlyIfOutside: true) { [weak self] in self?.nativeDisplay() }
    }

    func shutDownNow() {
        terminating = true
        stop()
        CGDisplayRestoreColorSyncSettings()
    }

    private func sleep(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }

    // MARK: Finding monitors

    /// Set by the tests to act out an unplugged monitor.
    static var hiddenForTesting: CGDirectDisplayID?

    static func online() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).filter { $0 != hiddenForTesting }
    }

    private func refreshMonitors() {
        let found = Self.online().compactMap { id -> Monitor? in
            guard CGDisplayIsBuiltin(id) == 0, CGDisplayVendorNumber(id) != Self.vendor,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                  let key = CFUUIDCreateString(nil, uuid) as String? else { return nil }
            // While mirrored, macOS hides the monitor's name and own mode. Keep what we knew.
            if CGDisplayMirrorsDisplay(id) != 0, var known = monitors.first(where: { $0.id == key }) {
                known.displayID = id
                return known
            }
            let all = (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode]) ?? []
            let nativeFlag: UInt32 = 0x0200_0000
            let native = all.filter { $0.ioFlags & nativeFlag != 0 }
            guard let best = (native.isEmpty ? all : native).max(by: { $0.pixelWidth < $1.pixelWidth })
            else { return nil }
            var (w, h) = (best.pixelWidth, best.pixelHeight)
            let b = CGDisplayBounds(id)
            if (b.width < b.height) != (w < h) { swap(&w, &h) }     // Rotated monitor.
            let hz = CGDisplayCopyDisplayMode(id)?.refreshRate ?? 0
            let screen = NSScreen.screens.first {
                ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value == id
            }
            return Monitor(id: key, displayID: id, name: screen?.localizedName ?? "Monitor",
                           width: w, height: h, hz: hz < 1 ? 60 : hz)
        }
        // A monitor that has just appeared turns Small UI on. With no monitor, nothing is applied
        // (the virtual screen comes down and brightness, cursor and keep-awake need a monitor).
        let arrived = monitors.isEmpty && found.contains(where: Self.supported)
        if found != monitors { monitors = found }
        if arrived, autoEnable, !enabled { enabled = true }
    }

    // MARK: Picture and power

    private func finish() {
        applyColor()
        updateAwake()
    }

    private func applyColor() {
        guard let id = selected?.displayID else { return }
        if let b = baseline, b.id != id { baseline = nil }
        if baseline == nil {
            if brightness == 1 && warmth == 0 { return }
            // Read a clean table: one left over from our own changes would make the brightness compound.
            CGDisplayRestoreColorSyncSettings()
            var r = [Float](repeating: 0, count: 256), g = r, b = r, n: UInt32 = 0
            guard CGGetDisplayTransferByTable(id, 256, &r, &g, &b, &n) == .success, n > 1 else { return }
            baseline = (id, Array(r.prefix(Int(n))), Array(g.prefix(Int(n))), Array(b.prefix(Int(n))))
        }
        guard let base = baseline else { return }
        let light = Float(brightness), warm = Float(warmth)
        let r = base.r.map { $0 * light }
        let g = base.g.map { $0 * light * (1 - 0.2 * warm) }
        let b = base.b.map { $0 * light * (1 - 0.5 * warm) }
        CGSetDisplayTransferByTable(id, UInt32(r.count), r, g, b)
    }

    private func updateAwake() {
        let want = keepAwake && selected != nil
        if want && awakeAssertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Small UI: keep screens awake" as CFString, &awakeAssertion)
        } else if !want && awakeAssertion != 0 {
            IOPMAssertionRelease(awakeAssertion)
            awakeAssertion = 0
        }
    }

    // MARK: Login

    var openAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            loginError = nil
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                if newValue && SMAppService.mainApp.status == .requiresApproval {
                    loginError = "Allow Small UI in System Settings > General > Login Items."
                    SMAppService.openSystemSettingsLoginItems()
                }
            } catch {
                loginError = "Could not change this. Move Small UI to Applications and try again."
            }
        }
    }
}
