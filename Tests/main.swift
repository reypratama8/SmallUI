import AppKit
import SwiftUI
// Drives the real controller against the connected monitor, then renders the panel.
// Run through build.sh test. The monitor will flicker.
@MainActor func ids() -> [CGDirectDisplayID] { DisplayController.online() }
@MainActor func run() async {
    for k in ["enabled","sixths","sharp","brightness","warmth","keepAwake","monitorID","smoothCursor"] { UserDefaults.standard.removeObject(forKey: k) }
    var failures = 0
    func check(_ name: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", name); if !ok { failures += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    func settle(_ c: DisplayController) async { await wait(1.2); for _ in 0..<60 where c.status == .working { await wait(0.2) }; await wait(2) }
    let c = DisplayController(); await settle(c)
    guard let m = c.selected else { print("no monitor"); exit(1) }
    print(m); let before = CGDisplayBounds(m.displayID), count = ids().count
    check("starts off", c.status == .off)
    func shows(_ w: Int, _ px: Int) -> Bool {
        let v = CGDisplayMirrorsDisplay(m.displayID)
        return v != 0 && Int(CGDisplayBounds(v).width) == w && CGDisplayCopyDisplayMode(v)?.pixelWidth == px && ids().count == count + 1
    }
    c.enabled = true; await settle(c); check("2560 sharp", shows(2560, 5120)); print("   ", c.status)
    c.smoother?.mouseMoved(); await wait(0.5); check("smoother runs on movement", c.smoother?.isRunning == true)
    await wait(3); check("smoother rests when idle", c.smoother?.isRunning == false)
    c.smoothCursor = false; check("smoother switch off", c.smoother == nil); c.smoothCursor = true
    c.sharp = false; await settle(c); check("2560 light", shows(2560, 2560))
    c.sharp = true; c.sixths = 6; await settle(c); check("1920 sharp", shows(1920, 3840))
    c.sixths = 12; await settle(c); check("3840 sharp", shows(3840, 7680)); print("   ", c.status)
    c.sixths = 7; c.sixths = 9; c.sixths = 8; await settle(c); check("rapid changes end at 2560", shows(2560, 5120))
    func blue() -> Float { var r = [Float](repeating: 0, count: 256), g = r, b = r, n: UInt32 = 0
        CGGetDisplayTransferByTable(m.displayID, 256, &r, &g, &b, &n); return b[Int(n) - 1] }
    await wait(1); let b0 = blue(); c.brightness = 0.6; c.warmth = 0.5; await wait(1)
    print("    blue", b0, "->", blue()); check("picture applies", abs(blue() - b0 * 0.45) < 0.02)
    c.sharp = false; await settle(c); check("picture kept, not compounded", abs(blue() - b0 * 0.45) < 0.02)
    c.brightness = 1; c.warmth = 0; await wait(0.3); check("picture resets", abs(blue() - b0) < 0.02)
    let kept = CGDisplayMirrorsDisplay(m.displayID), keptOrigin = CGDisplayBounds(kept).origin
    await wait(1.5)   // Let the app record the current position first.
    var cfg: CGDisplayConfigRef?; CGBeginDisplayConfiguration(&cfg)
    CGConfigureDisplayMirrorOfDisplay(cfg, m.displayID, kCGNullDirectDisplay)
    CGConfigureDisplayOrigin(cfg, kept, 5000, 0); CGCompleteDisplayConfiguration(cfg, .forAppOnly)
    await wait(9)
    check("lost mirroring is repaired on the same screen", kept != 0 && CGDisplayMirrorsDisplay(m.displayID) == kept)
    check("and put back where it was", CGDisplayBounds(kept).origin == keptOrigin); print("   ", CGDisplayBounds(kept).origin, keptOrigin)
    DisplayController.hiddenForTesting = m.displayID; c.request(); await wait(6)
    check("short disconnect keeps the screen", ids().contains(kept))
    DisplayController.hiddenForTesting = nil; await wait(3)
    check("and returns to it", CGDisplayMirrorsDisplay(m.displayID) == kept && c.status == .on(width: 2560, height: 1440, sharp: false))
    DisplayController.hiddenForTesting = m.displayID; c.request(); await wait(35)
    check("long disconnect removes the screen", !ids().contains(kept) && c.status == .noMonitor)
    DisplayController.hiddenForTesting = nil; c.request(); await settle(c)
    check("reconnecting brings it back", shows(2560, 2560))
    // The menu bar panel: always fully on screen, wherever the pointer is.
    let panel = StatusPanel { h in AnyView(PanelView(c: c, openFull: {}, height: h)) }
    for s in NSScreen.screens {
        for x in [s.frame.minX + 5, s.frame.midX, s.frame.maxX - 5] {
            panel.show(near: CGPoint(x: x, y: s.frame.maxY - 8)); await wait(0.3)
            check("panel on screen \(s.localizedName) x=\(Int(x))", panel.isVisible && s.visibleFrame.contains(panel.frame))
            panel.dismiss()
        }
    }
    check("panel shrinks on a short screen", StatusPanel.frame(size: CGSize(width: 400, height: 900), anchor: CGPoint(x: 10, y: 500),
          in: CGRect(x: 0, y: 0, width: 1000, height: 600)) == CGRect(x: 8, y: 12, width: 400, height: 584))
    // Windows keep their place on the monitor through every change. This needs Accessibility.
    var carriedTest: (() async -> Void)?
    if WindowMemory.allowed {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SU_WINDOWS"] ?? "")
        try? helper.run()
        func put(_ title: String, _ f: CGRect) { if let w = WindowMemory.live().first(where: { $0.title == title }) { WindowMemory.move(w.element, to: f) } }
        func found() -> [String: CGRect] { Dictionary(WindowMemory.live().filter { $0.title.hasPrefix("SU window") }.map { ($0.title, $0.frame) }, uniquingKeysWith: { a, _ in a }) }
        func frac(_ f: CGRect, _ b: CGRect) -> [Double] { [(f.minX - b.minX) / b.width, (f.minY - b.minY) / b.height, f.width / b.width, f.height / b.height] }
        func rect(_ f: [Double], _ b: CGRect) -> CGRect { CGRect(x: b.minX + f[0] * b.width, y: b.minY + f[1] * b.height, width: f[2] * b.width, height: f[3] * b.height) }
        func near(_ a: [Double], _ b: [Double]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 0.012 } }
        func native() -> CGRect { CGDisplayBounds(m.displayID) }
        func virtual() -> CGRect { CGDisplayBounds(CGDisplayMirrorsDisplay(m.displayID)) }
        func waitFor(_ s: Double, _ cond: () -> Bool) async -> Bool { var t = 0.0; while !cond() && t < s { await wait(0.25); t += 0.25 }; return cond() }
        func checkW(_ n: String, _ b: CGRect, _ ok: Bool) { check(n, ok); if !ok { print("       bounds", b); for (k, f) in found().sorted(by: { $0.key < $1.key }) { print("       ", k, f, frac(f, b), "want", want[k] ?? []) } } }
        let names = ["SU window A", "SU window B", "SU window C"]
        var want: [String: [Double]] = ["SU window A": [0.05, 0.10, 0.20, 0.30], "SU window B": [0.40, 0.30, 0.25, 0.30], "SU window C": [0.70, 0.40, 0.20, 0.30]]
        func inPlace(_ b: CGRect) -> Bool { let f = found(); return names.allSatisfy { n in f[n].map { b.contains(CGPoint(x: $0.midX, y: $0.midY)) && near(frac($0, b), want[n]!) } ?? false } }
        let vb = virtual(), main = CGDisplayBounds(CGMainDisplayID())
        for _ in 0..<40 where found().count < 4 { await wait(0.25) }
        for n in names { put(n, rect(want[n]!, vb)) }
        put("SU window D", CGRect(x: main.minX + 150, y: main.minY + 150, width: 320, height: 220))
        await wait(1)
        checkW("test windows are set up", vb, await waitFor(8) { found().count == 4 && inPlace(vb) })
        let control = found()["SU window D"]!
        func controlStill() -> Bool { found()["SU window D"].map { abs($0.minX - control.minX) < 2 && abs($0.minY - control.minY) < 2 && abs($0.width - control.width) < 2 } ?? false }
        c.enabled = false
        await wait(1)
        await settle(c)
        checkW("off: windows stay put on the monitor", native(), await waitFor(10) { inPlace(native()) }); check("off: main screen untouched", controlStill())
        want["SU window A"] = [0.20, 0.20, 0.25, 0.30]; put("SU window A", rect(want["SU window A"]!, native())); await wait(1)   // Rearranged while off.
        c.enabled = true; await settle(c)
        checkW("on: windows stay put, including the rearranged one", virtual(), await waitFor(12) { inPlace(virtual()) }); check("on: main screen untouched", controlStill())
        c.sixths = 7; await settle(c)
        checkW("size change: windows stay put", virtual(), await waitFor(12) { inPlace(virtual()) }); check("size change: main screen untouched", controlStill())
        carriedTest = {
            c.sixths = 8; await settle(c); _ = await waitFor(12) { inPlace(virtual()) }
            await c.shutDown()
            check("quit: windows go to the monitor's own desktop", await waitFor(3) { inPlace(native()) } && CGDisplayMirrorsDisplay(m.displayID) == 0)
            check("quit: main screen untouched", controlStill())
            helper.terminate()
        }
    } else { print("SKIP window carrying: this process has no Accessibility permission") }
    for (name, full) in [("full", true), ("short", false)] {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 720), styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = NSHostingView(rootView: PanelView(c: c, openFull: full ? nil : {}).background(Color(nsColor: .windowBackgroundColor))); w.setContentSize(w.contentView!.fittingSize); print("    panel", name, w.contentView!.fittingSize); w.setFrameOrigin(NSPoint(x: 100, y: 100)); w.orderFront(nil); await wait(0.8)
        let v = w.contentView!, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/panel-\(name).png")); w.orderOut(nil)
    }
    c.enabled = false; await settle(c)
    check("smoother gone when off", c.smoother == nil)
    check("off restores monitor", c.status == .off && CGDisplayMirrorsDisplay(m.displayID) == 0 && ids().count == count && CGDisplayBounds(m.displayID) == before)
    if let q = carriedTest { await q() }
    print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
}
MainActor.assumeIsolated { NSApplication.shared.setActivationPolicy(.accessory); Task { await run() }; NSApplication.shared.run() }
