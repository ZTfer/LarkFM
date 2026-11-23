import AppKit
import SwiftUI

/// Height of the sidebar spacer and the content toolbar. Traffic lights are
/// centered in this row so they line up with the toolbar title.
enum MacShellMetrics {
    static let headerHeight: CGFloat = 40
}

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
                    // Delivered on `.main`, but the block is still nonisolated
                    // under Swift 6; hop explicitly before touching AppKit.
                    MainActor.assumeIsolated {
                        view?.positionTrafficLights()
                    }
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

    override func layout() {
        super.layout()
        positionTrafficLights()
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
        // Let `.containerBackground(.ultraThickMaterial, for: .window)` show through.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        if !didApply {
            didApply = true
            coordinator?.startObserving(window, view: self)
        }
        positionTrafficLights()
    }

    private var isPositioningTrafficLights = false

    /// Centers the real window buttons in the custom header row. The system
    /// titlebar is shorter than that row, so centering in the button container
    /// leaves the lights sitting above the toolbar title.
    func positionTrafficLights() {
        guard !isPositioningTrafficLights else { return }
        guard let window, !window.styleMask.contains(.fullScreen),
              let contentView = window.contentView, contentView.window === window else { return }
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let buttons = kinds.compactMap { window.standardWindowButton($0) }
        guard let first = buttons.first, let container = first.superview else { return }

        let headerHeight = MacShellMetrics.headerHeight
        // Window base coordinates stay bottom-left even when the SwiftUI
        // hosting view is flipped. Converting through contentView.bounds
        // put the buttons on the bottom edge.
        let contentInWindow = contentView.convert(contentView.bounds, to: nil)
        guard contentInWindow.height > headerHeight else { return }
        let originYInWindow = contentInWindow.maxY - (headerHeight + first.frame.height) / 2
        let originY = container.convert(NSPoint(x: 0, y: originYInWindow), from: nil).y
        let gap = trafficLightGap(between: buttons)
        let leading: CGFloat = 18

        isPositioningTrafficLights = true
        defer { isPositioningTrafficLights = false }
        for (index, button) in buttons.enumerated() {
            let origin = NSPoint(
                x: leading + CGFloat(index) * (button.frame.width + gap),
                y: originY
            )
            if button.frame.origin != origin {
                button.setFrameOrigin(origin)
            }
        }
    }

    /// Keep the spacing AppKit already chose. Fall back when the buttons have
    /// not been laid out yet.
    private func trafficLightGap(between buttons: [NSButton]) -> CGFloat {
        guard buttons.count > 1 else { return 8 }
        let measured = buttons[1].frame.minX - buttons[0].frame.maxX
        if measured > 1, measured < 24 { return measured }
        return 8
    }
}
