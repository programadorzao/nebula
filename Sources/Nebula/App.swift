import SwiftUI

struct NebulaMain: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var themeSettings = ThemeSettings.shared
    @AppStorage(MenuBarSetting.key) private var showInMenuBar = true

    /// The item reports that it is visible every time it is drawn, and any
    /// write to the setting, even of the same value, redraws the item and the
    /// menus. Passing `$showInMenuBar` straight in hung the app at launch.
    private var menuBarItemShown: Binding<Bool> {
        Binding(get: { showInMenuBar }, set: { if $0 != showInMenuBar { showInMenuBar = $0 } })
    }

    var body: some Scene {
        // A single `Window`, not a WindowGroup: there is never a second one.
        Window("Nebula", id: MainWindow.id) {
            ContentView()
                .frame(minWidth: 900, minHeight: 600)
                .environmentObject(themeSettings)
                .environment(\.locale, Language.current.locale)
                .tint(themeSettings.accentColor)
                .preferredColorScheme(themeSettings.colorSchemeOption.colorScheme)
                .transparentTitlebar() // no separate black title bar — content runs full-height behind it
        }
        .windowResizability(.contentSize)
        // AppDelegate opens it: at login it may stay closed, and links have
        // to work with or without it.
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
        .commands { MainWindowCommands() }

        MenuBarExtra(isInserted: menuBarItemShown) {
            MenuBarView().environmentObject(themeSettings).environment(\.locale, Language.current.locale)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }
}
