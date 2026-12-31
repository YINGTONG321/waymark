import SwiftUI

@main
struct WaymarkApp: App {
    @StateObject private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if appState.isConfigured {
                    FamilyMapView()
                } else {
                    OnboardingView()
                }
            }
            .environmentObject(appState)
            .onChange(of: scenePhase) { _, newPhase in
                appState.handleScenePhase(newPhase)
            }
        }
    }
}
