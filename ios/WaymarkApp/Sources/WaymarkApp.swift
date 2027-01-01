import SelfspaceUI
import SwiftUI

@main
struct WaymarkApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var themeStore = SelfspaceThemeStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environmentObject(themeStore)
                .environment(\.selfspaceTheme, themeStore.currentTheme)
                .preferredColorScheme(themeStore.currentTheme.appearance.colorScheme)
                .onChange(of: scenePhase) { _, newPhase in
                    appState.handleScenePhase(newPhase)
                }
        }
    }
}

private struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.selfspaceTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        Group {
            if appState.isConfigured {
                FamilyMapView()
            } else {
                OnboardingView()
            }
        }
        .tint(Color(hex: palette.accent))
        .fontDesign(theme.fontDesign.swiftUIDesign)
    }
}
