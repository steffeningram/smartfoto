import AppKit
import SwiftUI

// MARK: - ScrollZoomCatcher

/// Adds scroll-wheel / trackpad-scroll zoom over the spread canvas without
/// interfering with SwiftUI's click-to-select and drag-to-pan.
///
/// ### Why a local event monitor (not `scrollWheel` override)
/// An overlay `NSView` that overrides `scrollWheel(with:)` only receives the event
/// if it returns itself from `hitTest(_:)` — which would also steal mouse clicks
/// from the SwiftUI views beneath. Instead we install an
/// `NSEvent.addLocalMonitorForEvents(matching: .scrollWheel)` and override
/// `hitTest` to return `nil`, so the view never blocks pointer input. The monitor
/// consumes a scroll only when (a) a photo is selected and (b) the pointer is over
/// this view's bounds; otherwise the event passes through (filmstrip, lists, etc.).
struct ScrollZoomCatcher: NSViewRepresentable {

    /// True when a photo frame is selected (scroll should zoom it).
    var isActive: Bool
    /// Called with the scroll delta (positive = zoom in).
    var onZoom: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollZoomNSView {
        let v = ScrollZoomNSView()
        v.isActive = isActive
        v.onZoom = onZoom
        return v
    }

    func updateNSView(_ nsView: ScrollZoomNSView, context: Context) {
        nsView.isActive = isActive
        nsView.onZoom = onZoom
    }

    static func dismantleNSView(_ nsView: ScrollZoomNSView, coordinator: ()) {
        nsView.teardownMonitor()
    }
}

// MARK: - ScrollZoomNSView

final class ScrollZoomNSView: NSView {

    var isActive = false
    var onZoom: ((CGFloat) -> Void)?

    /// Touched only on the main actor, and in `deinit` once nothing else can
    /// reach the view; `nonisolated(unsafe)` lets `deinit` read it.
    nonisolated(unsafe) private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitorIfNeeded()
        } else {
            teardownMonitor()
        }
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard
                let self,
                self.isActive,
                let window = self.window,
                event.window === window
            else { return event }

            // Only consume scrolls that occur over the canvas region.
            let boundsInWindow = self.convert(self.bounds, to: nil)
            guard boundsInWindow.contains(event.locationInWindow) else { return event }

            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.deltaY
            guard delta != 0 else { return event }

            self.onZoom?(delta)
            return nil   // consume — don't let it scroll anything underneath
        }
    }

    func teardownMonitor() {
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }

    // Never intercept pointer events — clicks and drags go straight to SwiftUI.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // `deinit` is not main-actor isolated, so it removes the monitor directly
    // instead of calling the isolated `teardownMonitor()`.
    deinit {
        if let m = monitor { NSEvent.removeMonitor(m) }
    }
}
