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
                    view.positionTrafficLights()
                    DispatchQueue.main.async { view.positionTrafficLights() }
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
    }

    override func layout() {
        super.layout()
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
        coordinator?.startObserving(window, view: self)
        positionTrafficLights()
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
