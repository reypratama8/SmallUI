import AppKit
import SwiftUI

/// The menu bar panel. NSPopover places itself from the icon, which can sit off screen when the
/// menu bar is crowded. This places the panel from the pointer and keeps it fully on screen.
@MainActor
final class StatusPanel: NSPanel {
    static let width: CGFloat = 400
    static let margin: CGFloat = 8

    private let content: (CGFloat?) -> AnyView
    private let host: NSHostingView<AnyView>
    private var closedAt = Date.distantPast

    /// `content` receives a height when the screen is too short for the whole panel.
    init(content: @escaping (CGFloat?) -> AnyView) {
        self.content = content
        host = NSHostingView(rootView: content(nil))
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = host
    }

    override var canBecomeKey: Bool { true }
    override func resignKey() { super.resignKey(); dismiss() }
    override func cancelOperation(_ sender: Any?) { dismiss() }

    func dismiss() {
        guard isVisible else { return }
        closedAt = Date()
        orderOut(nil)
    }

    func toggle(near point: CGPoint) {
        if isVisible { return dismiss() }
        // A click on the icon first takes focus away, which closes the panel. Do not reopen it.
        if -closedAt.timeIntervalSinceNow < 0.3 { return }
        show(near: point)
    }

    func show(near point: CGPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        host.rootView = content(nil)
        let height = min(host.fittingSize.height, visible.height - 2 * Self.margin)
        host.rootView = content(height)
        setFrame(Self.frame(size: CGSize(width: Self.width, height: height), anchor: point, in: visible), display: true)
        orderFrontRegardless()
        makeKey()
        invalidateShadow()
    }

    /// Hangs from the top of the visible area, centered on the anchor, never past an edge.
    static func frame(size: CGSize, anchor: CGPoint, in visible: CGRect) -> CGRect {
        let w = min(size.width, visible.width - 2 * margin)
        let h = min(size.height, visible.height - 2 * margin)
        let x = min(max(anchor.x - w / 2, visible.minX + margin), visible.maxX - w - margin)
        return CGRect(x: x, y: visible.maxY - h - 4, width: w, height: h)
    }
}
