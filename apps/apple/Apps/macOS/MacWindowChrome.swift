import AppKit
import SwiftUI

/// Makes the SwiftUI window a transparent-titlebar shell so custom chrome can
/// sit under the real traffic lights.
struct MacWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = WindowChromeView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? WindowChromeView else { return }
        view.coordinator = context.coordinator
        view.configureIfNeeded()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var observers: [NSObjectProtocol] = []

        fileprivate func startObserving(_ window: NSWindow, view: WindowChromeView) {
            guard observers.isEmpty else { return }
            let names: [Notification.Name] = [
                NSWindow.didResizeNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification
            ]
            observers = names.map { name in
                NotificationCenter.default.addObserver(
                    forName: name,
                    object: window,
                    queue: .main
                ) { _ in
                    view.configureIfNeeded()
                    DispatchQueue.main.async { view.configureIfNeeded() }
                }
            }
        }
    }
}

fileprivate final class WindowChromeView: NSView {
    var coordinator: MacWindowChrome.Coordinator?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureIfNeeded()
        DispatchQueue.main.async { [weak self] in
            self?.configureIfNeeded()
        }
    }

    override func layout() {
        super.layout()
        guard let window else { return }
        hideTitlebarMaterial(in: window)
        positionTrafficLights()
    }

    func configureIfNeeded() {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        window.toolbar = nil
        window.titlebarAccessoryViewControllers = []
        window.isOpaque = false
        window.backgroundColor = .clear
        hideTitlebarMaterial(in: window)
        coordinator?.startObserving(window, view: self)
        positionTrafficLights()
    }

    /// The system titlebar draws its own blur on top of the content. Hide that
    /// material so the sidebar and page background reach the traffic lights.
    private func hideTitlebarMaterial(in window: NSWindow) {
        guard let close = window.standardWindowButton(.closeButton) else { return }
        var node: NSView? = close.superview
        var hops = 0
        while let current = node, hops < 8 {
            for subview in current.subviews where subview is NSVisualEffectView && !contains(subview, view: close) {
                guard !subview.isHidden else { continue }
                subview.alphaValue = 0
                subview.isHidden = true
            }
            node = current.superview
            hops += 1
            if current === window.contentView?.superview { break }
        }
    }

    private func contains(_ root: NSView, view: NSView) -> Bool {
        if root === view { return true }
        return root.subviews.contains { contains($0, view: view) }
    }

    func positionTrafficLights() {
        guard let window else { return }
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let buttons = kinds.compactMap { window.standardWindowButton($0) }
        guard let first = buttons.first, let container = first.superview else { return }
        let diameter = first.frame.width
        let gap: CGFloat = 8
        let leading: CGFloat = 18
        let y = max(0, (container.bounds.height - diameter) / 2)
        for (index, button) in buttons.enumerated() {
            let x = leading + CGFloat(index) * (diameter + gap)
            button.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }
}
