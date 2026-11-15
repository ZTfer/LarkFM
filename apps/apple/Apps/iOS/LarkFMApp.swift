import LarkFMInfrastructure
import SwiftUI

@main
struct LarkFMApp: App {
    @State private var services = ApplicationServices()

    var body: some Scene {
        WindowGroup {
            RootShellView(services: services)
        }
    }
}
