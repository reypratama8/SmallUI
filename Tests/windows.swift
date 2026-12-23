import AppKit
// Opens a few ordinary windows for the tests to move. It is another process, as real apps are.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
var keep: [NSWindow] = []
for (i, title) in ["SU window A", "SU window B", "SU window C", "SU window D"].enumerated() {
    let w = NSWindow(contentRect: NSRect(x: 200 + i * 60, y: 300, width: 300, height: 200),
                     styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    w.title = title
    w.isReleasedWhenClosed = false
    w.orderFrontRegardless()
    keep.append(w)
}
DispatchQueue.main.asyncAfter(deadline: .now() + 300) { exit(0) }
app.run()
