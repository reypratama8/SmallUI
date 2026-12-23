import SwiftUI

/// The full settings window, or with `openFull` set, the short menu bar panel.
struct PanelView: View {
    @ObservedObject var c: DisplayController
    var openFull: (() -> Void)?
    /// Only for the short panel, when the screen cannot hold all of it.
    var height: CGFloat?
    /// The alert the user closed. It returns when the status text changes.
    @State private var dismissedAlert: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            StatusHeader(symbol: symbol, tint: tint, title: "Small UI", subtitle: statusText, reduceMotion: reduceMotion)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)
            if isAlert, dismissedAlert != statusText {
                AlertBanner(text: statusText) { withAnimation(animation) { dismissedAlert = statusText } }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if openFull != nil {
                shortPanel
            } else {
                Form {
                    Section {
                        Toggle(isOn: $c.enabled) {
                            Text("Fit more on the monitor").font(.headline)
                            Text(statusText).foregroundStyle(isAlert ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        }
                    }
                    Section("Size") {
                        if c.monitors.count > 1 {
                            Picker("Monitor", selection: Binding(get: { c.selected?.id ?? "" }, set: { c.monitorID = $0 })) {
                                ForEach(c.monitors) { Text($0.name).tag($0.id) }
                            }
                        }
                        Picker("Desktop size", selection: $c.sixths) {
                            ForEach(DisplayController.sizes, id: \.self) { Text(label($0)).tag($0) }
                        }
                        Toggle(isOn: $c.sharp) {
                            Text("Sharper text")
                            Text("Uses more graphics power. Turn it off if the cursor lags.")
                        }
                    }
                    Section("Picture") {
                        Slider(value: $c.brightness, in: 0.3...1) { Text("Brightness") }
                        Slider(value: $c.warmth, in: 0...1) { Text("Warmth") }
                        Picker("Refresh rate", selection: $c.refresh) {
                            Text("30 Hz").tag(30)
                            Text("50 Hz").tag(50)
                            Text("60 Hz").tag(60)
                            Text("Match monitor").tag(0)
                        }
                        .pickerStyle(.menu)
                        Button("Reset picture") { c.brightness = 1; c.warmth = 0 }
                            .disabled(c.brightness == 1 && c.warmth == 0)
                    }
                    if openFull == nil {
                        Section("Cursor") {
                            Toggle(isOn: $c.smoothCursor) {
                                Text("Smoother cursor")
                                Text("Keeps the monitor redrawing while the mouse moves.")
                            }
                        }
                        Section("General") {
                            Toggle(isOn: $c.autoEnable) {
                                Text("Turn on when a second monitor is connected")
                                Text("Small UI starts by itself when a monitor appears while the app is running.")
                            }
                            Toggle(isOn: Binding(get: { c.openAtLogin }, set: { c.openAtLogin = $0 })) {
                                Text("Open at login")
                                if let e = c.loginError { Text(e).foregroundStyle(.red) }
                            }
                            Toggle("Keep screens awake while the monitor is connected", isOn: $c.keepAwake)
                            Toggle(isOn: $c.rememberWindows) {
                                Text("Keep windows in place")
                                Text("Windows stay at the same spot on the monitor when Small UI turns on, off or quits.")
                                if c.rememberWindows && !c.accessGranted {
                                    Text("Needs permission: System Settings > Privacy & Security > Accessibility.")
                                        .foregroundStyle(.red)
                                    Button("Open Settings") { WindowMemory.openSettings() }
                                }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .fixedSize(horizontal: false, vertical: false)
                Divider()
                HStack {
                    Text("⌃⌥⌘0 turns it on or off").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Text(AppInfo.versionText).font(.caption).foregroundStyle(.tertiary)
                    Button("Hide") { NSApp.keyWindow?.performClose(nil) }
                }
                .padding(12)
            }
        }
        .frame(width: 400)
        .frame(height: openFull == nil ? fullHeight : height)
        .animation(animation, value: statusText)
        .animation(animation, value: c.enabled)
    }

    /// The menu bar panel: the essentials, with the rest one click away.
    private var shortPanel: some View {
        VStack(spacing: 12) {
            OnOffRow(isOn: $c.enabled, reduceMotion: reduceMotion)
            VStack(spacing: 10) {
                Picker("Desktop size", selection: $c.sixths) {
                    ForEach(DisplayController.sizes, id: \.self) { Text(label($0)).tag($0) }
                }
                Slider(value: $c.brightness, in: 0.3...1) { Text("Brightness") }
            }
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Divider()
            HStack(spacing: 8) {
                Button { openFull?() } label: { Label("Open Small UI", systemImage: "slider.horizontal.3") }
                    .buttonStyle(.borderedProminent)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.bordered)
            }
            Text(AppInfo.versionText).font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private var animation: Animation? { reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.78) }

    /// The whole list, or as much as a small screen can hold. The list scrolls if it is shorter.
    private var fullHeight: CGFloat { min(720, (NSScreen.main?.visibleFrame.height ?? 760) - 40) }

    /// Red when the feature is not running for a reason the user needs to notice.
    private var isAlert: Bool {
        switch c.status {
        case .failed, .tooLarge: return true
        default: return false
        }
    }

    /// Two displays when on, one when off, matching the menu bar icon.
    private var symbol: String { c.enabled ? "display.2" : "display" }

    /// Green running, yellow on but not running, grey off.
    private var tint: Color {
        switch c.status {
        case .on: return .green
        case .working, .noMonitor, .tooLarge: return .yellow
        case .off, .failed: return .secondary
        }
    }

    private var statusText: String {
        switch c.status {
        case .off: return c.selected.map { "Off. \($0.name) is at its normal size." } ?? "Off. No monitor connected."
        case .noMonitor: return "Waiting for a monitor to be connected."
        case .working: return "Changing the display…"
        case .tooLarge: return "Off. The monitor is bigger than Full HD, so Small UI is not needed."
        case .on(let w, let h, let sharp):
            let note = c.sharp && !sharp ? " Sharper text is not available at this size." : ""
            return "\(c.selected?.name ?? "Monitor") shows \(w) × \(h).\(note)"
        case .failed(let message): return message
        }
    }

    private func label(_ sixths: Int) -> String {
        let change = sixths == 6 ? "normal size" : "\(Int((100 - 600 / Double(sixths)).rounded()))% smaller"
        guard let m = c.selected else { return change }
        let s = c.size(of: m, sixths: sixths)
        return "\(s.width) × \(s.height), \(change)"
    }
}

/// The icon, title and status line at the top of the panel. The icon animates when its state changes.
struct StatusHeader: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    let reduceMotion: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 46, height: 46)
                .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .id(symbol)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.6), value: symbol)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A warning under the header. Closing it hides it until the status changes.
struct AlertBanner: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: onDismiss) { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Dismiss")
        }
        .padding(10)
        .background(.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Keyboard shortcut shown as keycaps, like the system does.
struct Keycaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.caption.weight(.medium))
                    .frame(minWidth: 16)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityLabel("Control Option Command 0")
    }
}

/// The main switch as a large row, so it is easy to find and hit.
struct OnOffRow: View {
    @Binding var isOn: Bool
    let reduceMotion: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Fit more on the monitor").font(.headline)
                HStack(spacing: 6) {
                    Text("Turn on or off").font(.caption).foregroundStyle(.secondary)
                    Keycaps(keys: ["⌃", "⌥", "⌘", "0"])
                }
            }
        }
        .toggleStyle(.switch)
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isOn)
    }
}

/// Read from the app's own Info.plist, so it always matches the installed build.
enum AppInfo {
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "Small UI \(v) (\(b))"
    }
}
