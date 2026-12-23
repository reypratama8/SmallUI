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

    /// Lets the menu bar icon stay highlighted while the panel is open.
    var onVisibilityChange: ((Bool) -> Void)?

    private var closing = false

    /// Shrinks back into the menu bar icon and fades out. Skipped when Reduce Motion is on.
    func dismiss() {
        guard isVisible, !closing else { return }
        closedAt = Date()
        onVisibilityChange?(false)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return orderOut(nil) }
        closing = true
        let duration = 0.14
        if let layer = contentView?.layer {
            let shrink = CABasicAnimation(keyPath: "transform")
            shrink.fromValue = layer.transform
            shrink.toValue = Self.squashed
            shrink.duration = duration
            shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            shrink.fillMode = .forwards
            shrink.isRemovedOnCompletion = false
            layer.add(shrink, forKey: "shrink")
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.finishClosing() }
        })
    }

    private func finishClosing() {
        orderOut(nil)
        contentView?.layer?.removeAnimation(forKey: "shrink")
        contentView?.layer?.removeAnimation(forKey: "expand")
        alphaValue = 1
        closing = false
    }

    /// The panel starts this flat and narrow, so it looks like it grows out of the menu bar.
    private static let squashed = CATransform3DMakeScale(0.92, 0.5, 1)

    /// Pins the panel's top edge to the menu bar, under the icon, so it grows downward from there.
    private func pinTop(under x: CGFloat) {
        guard let view = contentView else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let ax = min(max((x - frame.minX) / max(frame.width, 1), 0), 1)
        layer.anchorPoint = CGPoint(x: ax, y: 1)
        layer.position = CGPoint(x: ax * view.bounds.width, y: view.bounds.height)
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
        onVisibilityChange?(true)
        playOpenAnimation(anchorX: point.x)
    }

    /// The panel unfolds from the menu bar icon with a soft spring. Skipped when Reduce Motion is on.
    private func playOpenAnimation(anchorX: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        pinTop(under: anchorX)
        guard let layer = contentView?.layer else { return }
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
        let expand = CASpringAnimation(keyPath: "transform")
        expand.fromValue = Self.squashed
        expand.toValue = CATransform3DIdentity
        expand.damping = 18
        expand.stiffness = 260
        expand.duration = expand.settlingDuration
        layer.add(expand, forKey: "expand")
    }

    /// Hangs from the top of the visible area, centered on the anchor, never past an edge.
    static func frame(size: CGSize, anchor: CGPoint, in visible: CGRect) -> CGRect {
        let w = min(size.width, visible.width - 2 * margin)
        let h = min(size.height, visible.height - 2 * margin)
        let x = min(max(anchor.x - w / 2, visible.minX + margin), visible.maxX - w - margin)
        return CGRect(x: x, y: visible.maxY - h - 4, width: w, height: h)
    }
}
