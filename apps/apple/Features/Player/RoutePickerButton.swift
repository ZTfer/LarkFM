import SwiftUI

/// System output picker. The glyph matches the player toolbar's AirPlay slot.
struct RoutePickerButton: View {
    var body: some View {
        #if os(macOS)
        MacAirPlayRouteButton()
            .frame(width: 18, height: 18)
            .accessibilityLabel(String(localized: "Output device"))
        #else
        Image(systemName: "airplay.audio")
            .font(.system(size: 13))
            .accessibilityLabel(String(localized: "Output device"))
        #endif
    }
}

#if os(macOS)
import AVKit

private struct MacAirPlayRouteButton: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        return view
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {}
}
#endif
