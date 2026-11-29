import SwiftUI

@main
struct LiteratureLegendsApp: App {
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if UITestLaunch.isDiscover {
                    DiscoverUITestHarness()
                } else {
                    ContentView()
                }
                #else
                ContentView()
                #endif
            }
            .preferredColorScheme(appearance.colorScheme)
        }
    }
}
