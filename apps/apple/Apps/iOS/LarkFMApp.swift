import SwiftUI

@main
struct LarkFMApp: App {
    var body: some Scene {
        WindowGroup {
            ContentUnavailableView(
                "LarkFM for iPhone and iPad is not ready",
                systemImage: "headphones",
                description: Text("The current app is the Mac version. This target does not open the Mac library or cloud accounts.")
            )
        }
    }
}
