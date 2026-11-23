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
        view.scheduleConfigure()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var observers: [NSObjectProtocol] = []

        fileprivate func startObserving(_ window: NSWindow, view: WindowChromeView) {
            guard observers.isEmpty else { return }
            observers = [
                NotificationCenter.default.addObserver(
                    forName: NSWindow.didResizeNotification,
                    object: window,
                    queue: .main
                ) { [weak view] _ in
                    view?.positionTrafficLights()
                }
            ]
        }
    }
}

fileprivate final class WindowChromeView: NSView {
    var coordinator: MacWindowChrome.Coordinator?
    private var configureScheduled = false
    private var didApply = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleConfigure()
    }

    /// Window mutations during SwiftUI update or AppKit layout trap with
    /// EXC_BREAKPOINT. Apply the titlebar on the next turn instead.
    func scheduleConfigure() {
        guard window != nil, !configureScheduled else { return }
        configureScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.configureScheduled = false
            self.applyChrome()
        }
    }

    private func applyChrome() {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
        window.isMovableByWindowBackground = true
        if !didApply {
            didApply = true
            coordinator?.startObserving(window, view: self)
        }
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
            let origin = NSPoint(x: x, y: y)
            if button.frame.origin != origin {
                button.setFrameOrigin(origin)
            }
        }
    }
}
