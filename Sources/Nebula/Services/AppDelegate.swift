import AppKit
import Carbon
import Combine
import SwiftUI
import WidgetKit

/// Everything that has to work without a window: links, the Dock, quitting,
/// and what used to start when the window first appeared.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var accentSync: AnyCancellable?

    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            // First of all: macOS is about to ask it which widgets exist.
            WidgetProcess.restartIfReplaced()
            // Before any link arrives. Creating the controllers is also what
            // clears a state left by a crash.
            _ = AwakeController.shared
            _ = AudioController.shared
            let center = ProtectionCenter.shared
            center.prepareWidgetLinks()
            // The lock's own panel is outside every SwiftUI window.
            accentSync = ThemeSettings.shared.$accentColor.sink { center.accentColor = $0 }
            QuitGuard.shared.start()
            DiskWidgetRefresh.start()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppLanguage.share()
            let atLogin = AppLaunch.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
            if AppLaunch.opensWindow(atLogin: atLogin, menuBarOn: MenuBarSetting.isOn) { MainWindow.show() }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { urls.forEach(LinkHandler.handle) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainActor.assumeIsolated { MainWindow.show() }
        return false
    }

    /// Never, with or without the menu bar item: closing a window in the
    /// middle of a removal must not cut it short. A single `Window` scene
    /// would quit here by default.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { QuitGuard.shared.shouldTerminate() }
    }
}

extension ThemeSettings {
    /// One for the app: the window, the menu bar and the locks all follow it.
    static let shared = ThemeSettings()
}

/// Keeps the widgets in the language of the app.
@MainActor
enum AppLanguage {
    static func choose(_ language: Language?) {
        guard language != Language.choice else { return }
        Language.choice = language
        share()
    }

    static func share() {
        guard SharedStore.savedLanguage() != Language.current else { return }
        SharedStore.saveLanguage(Language.current)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

enum AppLaunch {
    /// Opened at login, Nebula stays in the menu bar. Without the item there
    /// would be no sign of it, so the window opens.
    static func opensWindow(atLogin: Bool, menuBarOn: Bool) -> Bool { !(atLogin && menuBarOn) }

    /// macOS marks the open event of a login item (`keyAELaunchedAsLogInItem`,
    /// AERegistry.h). Only meaningful inside applicationDidFinishLaunching.
    /// Without the mark the window opens as usual.
    static func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}

/// "Mostrar na barra de menus", on unless turned off.
enum MenuBarSetting {
    static let key = "general.showInMenuBar"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// The app's only window. It is a `Window` scene, so opening it again brings
/// the same one to the front instead of making another.
@MainActor
enum MainWindow {
    static let id = "main"
    fileprivate static var open: (() -> Void)?

    static func show() {
        open?()
        NSApp.activate()
    }
}

/// `openWindow` only exists inside SwiftUI. The menus are the one part of it
/// that is there from launch, with no window and no menu bar item.
struct MainWindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = MainWindow.open = { [openWindow] in openWindow(id: MainWindow.id) }
        // Nothing to add: the Janela menu already lists the window by itself.
        CommandGroup(after: .help) { EmptyView() }
    }
}

/// Which channel the window shows. Outside the window so links and the menu
/// bar can choose it before it exists.
@MainActor
final class Navigator: ObservableObject {
    static let shared = Navigator()
    @Published var selection: Channel? = .home

    private init() {}

    func open(_ channel: Channel) {
        selection = channel
        MainWindow.show()
    }
}

@MainActor
enum LinkHandler {
    static func handle(_ url: URL) {
        let navigator = Navigator.shared
        switch NebulaLink.parse(url, code: SharedStore.linkCode()) {
        case .ignore: break
        case .open(let channel): navigator.open(channel)
        case .lock(let mode):
            navigator.open(.protection)
            // After the window is up, or it could take the keyboard from the
            // dark screen.
            DispatchQueue.main.async { ProtectionCenter.shared.lock(mode) }
        case .awakeStart(let minutes):
            navigator.open(.awake)
            AwakeController.shared.start(minutes: minutes)
        case .awakeStop:
            navigator.open(.awake)
            AwakeController.shared.stop()
        }
    }
}
