import SwiftUI
import AppKit

// Keeps the whole window on the screen. macOS moves a window over when a display is unplugged, but keeps its old width, so one
// sized for a big monitor ran off the edge of the laptop's own screen (and was saved like that for next time).

struct WindowFit: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { FitView() }
    func updateNSView(_ view: NSView, context: Context) {}

    /// The window's frame once it fits: no larger than the usable screen, and entirely on it. Nil when it already does.
    static func fitted(_ window: NSRect, in screen: NSRect) -> NSRect? {
        if screen.contains(window) { return nil }
        let w = min(window.width, screen.width), h = min(window.height, screen.height)
        return NSRect(x: max(screen.minX, min(window.minX, screen.maxX - w)), y: max(screen.minY, min(window.minY, screen.maxY - h)), width: w, height: h)
    }

    private final class FitView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
            // The saved frame is put back just after this, so look again once it is.
            for wait in [0.0, 0.3] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.fit() } }
        }
        deinit { NotificationCenter.default.removeObserver(self) }

        /// macOS moves windows itself first; a second look catches what it did with this one.
        @objc private func screensChanged() {
            for wait in [0.1, 1.0] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.fit() } }
        }

        private func fit() {
            guard let window, !window.styleMask.contains(.fullScreen), !window.isMiniaturized,
                  let screen = window.screen ?? NSScreen.main, let f = WindowFit.fitted(window.frame, in: screen.visibleFrame) else { return }
            window.setFrame(f, display: true, animate: false)
        }
    }
}
