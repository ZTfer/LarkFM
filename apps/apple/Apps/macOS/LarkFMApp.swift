import LarkFMInfrastructure
import SwiftUI

@main
struct LarkFMApp: App {
    @State private var services = ApplicationServices()

    var body: some Scene {
        WindowGroup {
            RootShellView(services: services)
                .frame(minWidth: 720, minHeight: 480)
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
