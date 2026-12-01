import SwiftUI

enum PlayerRoutePicker {
    @MainActor static var content: AnyView = AnyView(
        Image(systemName: "airplay.audio")
            .font(.system(size: 13))
            .frame(width: 18, height: 18)
    )
}

/// Output picker slot. macOS installs `AVRoutePickerView` from the app target.
struct RoutePickerButton: View {
    var body: some View {
        PlayerRoutePicker.content
            .accessibilityLabel(String(localized: "Output device"))
    }
}
