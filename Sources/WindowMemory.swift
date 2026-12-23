import AppKit
import ApplicationServices

/// A window's place on a desktop as fractions of that desktop's size, so it can be put at the
/// same spot on a desktop of another size.
struct CarriedWindow: Equatable, Codable {
    var app: String
    var title: String
    var x, y, w, h: Double
}

/// Carries windows across a change of the monitor's desktop. macOS sends them to the main
/// screen whenever the desktop changes and cannot do better, so we put them back.
/// Moving other apps' windows needs the Accessibility permission.
enum WindowMemory {
    static var ignoredPID = getpid()

    static var allowed: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    struct Live {
        var app: String
        var title: String
        var element: AXUIElement
        var frame: CGRect
    }

    private static func value<T>(_ e: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    /// Ordinary windows of regular apps, as macOS reports them in global top-left coordinates.
    static func live() -> [Live] {
        var out: [Live] = []
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != ignoredPID {
            guard let id = app.bundleIdentifier ?? app.localizedName else { continue }
            let el = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(el, 0.3)     // An app that hangs must not stall us.
            guard let windows: [AXUIElement] = value(el, kAXWindowsAttribute) else { continue }
            for w in windows {
                let subrole: String? = value(w, kAXSubroleAttribute)
                let minimized: Bool? = value(w, kAXMinimizedAttribute)
                let full: Bool? = value(w, "AXFullScreen")
                let pos: AXValue? = value(w, kAXPositionAttribute), size: AXValue? = value(w, kAXSizeAttribute)
                var p = CGPoint.zero, s = CGSize.zero
                guard subrole == kAXStandardWindowSubrole as String, minimized != true, full != true,
                      let pos, let size, AXValueGetValue(pos, .cgPoint, &p), AXValueGetValue(size, .cgSize, &s)
                else { continue }
                out.append(Live(app: id, title: value(w, kAXTitleAttribute) ?? "", element: w,
                                frame: CGRect(origin: p, size: s)))
            }
        }
        return out
    }

    private static func centre(_ f: CGRect) -> CGPoint { CGPoint(x: f.midX, y: f.midY) }

    /// A desktop too small to be real means the display is not there, and nothing should move to it.
    static func sane(_ bounds: CGRect) -> Bool { bounds.width >= 640 && bounds.height >= 360 }

    /// True when the window can be told apart from the app's others, by title or by being alone.
    private static func identifiable(_ w: Live, among all: [Live]) -> Bool {
        let sameApp = all.filter { $0.app == w.app }
        return sameApp.count == 1 || (!w.title.isEmpty && sameApp.filter { $0.title == w.title }.count == 1)
    }

    /// The windows whose middle is on the desktop `bounds`.
    static func capture(on bounds: CGRect) -> [CarriedWindow] {
        guard sane(bounds) else { return [] }
        let all = live()
        return all.filter { bounds.contains(centre($0.frame)) && $0.frame.width >= 80 && $0.frame.height >= 50
                            && identifiable($0, among: all) }.map {
            CarriedWindow(app: $0.app, title: $0.title,
                          x: ($0.frame.minX - bounds.minX) / bounds.width, y: ($0.frame.minY - bounds.minY) / bounds.height,
                          w: $0.frame.width / bounds.width, h: $0.frame.height / bounds.height)
        }
    }

    /// Puts each carried window at the same spot on `bounds`, wherever it is now. With
    /// `onlyIfOutside`, leaves alone any that are already on `bounds`. Returns how many it moved.
    @discardableResult
    static func place(_ carried: [CarriedWindow], onto bounds: CGRect, onlyIfOutside: Bool = false) -> Int {
        guard sane(bounds) else { return 0 }
        let all = live()
        var open = all
        var moved = 0
        for c in carried where [c.x, c.y, c.w, c.h].allSatisfy(\.isFinite) && c.w > 0 && c.h > 0 {
            var i = open.firstIndex { $0.app == c.app && $0.title == c.title && identifiable($0, among: all) }
            if i == nil {   // The title changed, such as a tab or document name. A lone window is still it.
                let mine = open.indices.filter { open[$0].app == c.app }
                if mine.count == 1, carried.filter({ $0.app == c.app }).count == 1 { i = mine[0] }
            }
            guard let i else { continue }
            let win = open.remove(at: i)
            if onlyIfOutside, bounds.contains(centre(win.frame)) { continue }
            // Never smaller than a usable window, and never larger than the desktop.
            let size = CGSize(width: min(max(c.w * bounds.width, min(200, bounds.width)), bounds.width),
                              height: min(max(c.h * bounds.height, min(120, bounds.height)), bounds.height))
            let x = min(max(bounds.minX + c.x * bounds.width, bounds.minX), bounds.maxX - size.width)
            let y = min(max(bounds.minY + c.y * bounds.height, bounds.minY), bounds.maxY - size.height)
            let target = CGRect(origin: CGPoint(x: x, y: y), size: size)
            let f = win.frame
            if abs(f.minX - x) < 2, abs(f.minY - y) < 2, abs(f.width - size.width) < 2, abs(f.height - size.height) < 2 { continue }
            move(win.element, to: target)
            moved += 1
        }
        return moved
    }

    static func move(_ e: AXUIElement, to f: CGRect) {
        var p = f.origin, s = f.size
        // Some apps clamp a move until the size fits, so move, resize, then move again.
        for step in 0..<3 {
            if step == 1, let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, v) }
            else if step != 1, let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v) }
        }
    }
}
