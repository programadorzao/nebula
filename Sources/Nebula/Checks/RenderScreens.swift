import SwiftUI
import AppKit

/// `Nebula --render <folder> [channel…]`: draws each screen to a PNG, to look
/// at the design without opening the app over whatever the user is doing.
/// Runs with its own preferences (this executable has no bundle identifier)
/// and its own shared store. Pass `accent=RRGGBB`, `scheme=light|dark` or
/// `size=900x600` to vary.
@MainActor
enum RenderScreens {
    static func main(folder: String, only: [String]) {
        ActionBar.flat = true
        SharedStore.suiteInUse = "nebula-render"
        let options = Dictionary(only.filter { $0.contains("=") }.map { text -> (String, String) in
            let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
            return (parts[0], parts[1])
        }, uniquingKeysWith: { $1 })
        let names = only.filter { !$0.contains("=") }
        let channels = names.isEmpty ? Channel.allCases : names.compactMap(Channel.init(rawValue:))
        let out = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let theme = ThemeSettings()
        theme.accentColor = Color(hex: options["accent"].flatMap { UInt32($0, radix: 16) } ?? 0x7724FD)
        theme.colorSchemeOption = options["scheme"].flatMap(ColorSchemeOption.init(rawValue:)) ?? .dark
        // Neither shows up in the picture, and they'd leave black behind.
        theme.desktopVibrancy = false
        theme.glassOnBackground = false
        let parts = (options["size"] ?? "1080x720").split(separator: "x").compactMap { Double($0) }
        let size = parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : CGSize(width: 1080, height: 720)

        Task {
            let wait = options["wait"].flatMap(Double.init) ?? 1.5
            func file(_ name: String) -> URL { out.appendingPathComponent("\(name)\(options["suffix"] ?? "").png") }
            for channel in channels {
                Navigator.shared.selection = channel
                await draw(ContentView().frame(width: size.width, height: size.height), theme: theme, size: size, wait: wait, to: file(channel.rawValue))
            }
            // Not a channel: the panel under the menu bar icon.
            if names.contains("menuBarPanel") {
                let panel = MenuBarView().environmentObject(theme)
                await draw(panel, theme: theme, size: NSHostingController(rootView: panel).view.fittingSize, wait: wait, to: file("menuBarPanel"))
            }
            if names.contains("infoPopups") {
                let popups = LazyVGrid(columns: Array(repeating: GridItem(.fixed(352), alignment: .top), count: 3), spacing: 16) {
                    ForEach(InfoText.all, id: \.title) { InfoPopup(info: $0).background(.background, in: .rect(cornerRadius: 12)) }
                }
                .padding(16)
                await draw(popups.background(Color.gray), theme: theme, size: CGSize(width: 1110, height: 1600), wait: wait, to: file("infoPopups"))
            }
            exit(0)
        }
        app.run()
    }

    private static func draw<Screen: View>(_ screen: Screen, theme: ThemeSettings, size: CGSize, wait: Double, to file: URL) async {
        let view = screen
            .environmentObject(theme)
            .tint(theme.accentColor)
            .preferredColorScheme(theme.colorSchemeOption.colorScheme)
        // Behind the wallpaper: windows outside every display aren't drawn.
        let origin = NSScreen.main.map { CGPoint(x: $0.frame.minX + 40, y: $0.frame.minY + 40) } ?? .zero
        let window = NSWindow(contentRect: CGRect(origin: origin, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unifiedCompact
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: theme.colorSchemeOption == .light ? .aqua : .darkAqua)
        window.contentViewController = NSHostingController(rootView: view)
        window.setFrameOrigin(origin)
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(wait))
        if let image = capture(window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? png.write(to: file)
            print(file.path)
        } else {
            print("sem imagem: \(file.lastPathComponent)")
        }
        window.orderOut(nil)
    }

    /// What the views draw by themselves: real glass, desktop vibrancy and the
    /// system sidebar list only exist in the window server, whose picture
    /// needs the screen recording permission.
    private static func capture(_ window: NSWindow) -> CGImage? {
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }
}
