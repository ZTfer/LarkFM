import AVKit
import SwiftUI

enum MacRoutePickerInstall {
    @MainActor static func install() {
        PlayerRoutePicker.content = AnyView(
            MacAirPlayRouteButton()
                .frame(width: 18, height: 18)
        )
    }
}

struct MacAirPlayRouteButton: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        return view
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {}
}
