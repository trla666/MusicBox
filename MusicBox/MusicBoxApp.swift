import SwiftUI

@main
struct MusicBoxApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(LibraryStore.shared)
                .environmentObject(PlayerEngine.shared)
                .preferredColorScheme(.dark)
        }
    }
}
