import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var awake = AwakeController.shared
    @ObservedObject private var navigator = Navigator.shared
    /// Which tool groups are expanded in the sidebar. Plain `Section` doesn't
    /// collapse on its own — this drives `Section(isExpanded:)`, the actual
    /// API for a disclosure-triangle sidebar section.
    @State private var expandedGroups: Set<String> = Set(ToolCatalog.groups.map(\.id))

    var body: some View {
        ZStack {
            // Real desktop vibrancy first (the window itself is non-opaque —
            // see transparentTitlebar()), then our own violet wash on top of
            // it at partial opacity so the real wallpaper still shows
            // through, the way the reference widget does.
            if theme.desktopVibrancy {
                DesktopVibrancyView().ignoresSafeArea()
            }
            AmbientBackground().ignoresSafeArea()

            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
            } detail: {
                ZStack(alignment: .top) {
                    detailContent
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .mainBackgroundGlass(
                    enabled: theme.glassOnBackground,
                    tint: theme.accentColor,
                    intensity: theme.glassIntensity
                )
            }
        }
    }

    private var selection: Channel? {
        get { navigator.selection }
        nonmutating set { navigator.selection = newValue }
    }

    // MARK: - Sidebar
    //
    // A real system List inside NavigationSplitView — on macOS 26 the Sidebar
    // already gets Liquid Glass automatically from the OS (vibrancy,
    // specular highlight, correct selection state, Reduce Transparency
    // support, all of it). Hand-building this with manual glassEffect() was
    // the mistake: it fought the system instead of using what it gives for
    // free, and content panels are never supposed to carry glass of their
    // own in the first place — only floating controls do.
    private var sidebar: some View {
        VStack(spacing: 0) {
            // No `selection:` binding on this List on purpose: macOS always
            // draws a sidebar List's native selection highlight in the
            // *system* accent color (System Settings' own accent), not the
            // app's `.tint()` — `.tint()` on the List did nothing for it.
            // Dropping the binding means List draws no selection of its own
            // at all, so each row paints its own highlight with
            // `.listRowBackground`, in the color the user actually picked —
            // same trick `settingsRow` below already used successfully.
            List {
                sidebarRow(.home)

                ForEach(ToolCatalog.groups) { group in
                    Section(isExpanded: isExpanded(group.id)) {
                        ForEach(group.channels) { channel in
                            sidebarRow(channel)
                        }
                    } header: {
                        Text(group.title)
                    }
                }
            }
            .listStyle(.sidebar)
            // No .navigationTitle: without fullSizeContentView there's no more
            // overlap risk from it, but it's still not needed — the brand is
            // already shown inside each channel's own header text.

            // Configurações sits on its own below the scrollable list — out
            // of the List entirely, so it stays pinned at the bottom no
            // matter how many channels get added above it, the way most
            // apps keep settings separate from the main navigation list.
            Divider()
            settingsRow
        }
    }

    private func sidebarRow(_ channel: Channel) -> some View {
        let isSelected = selection == channel
        return Button {
            selection = channel
        } label: {
            HStack(spacing: 10) {
                IconBadge(systemImage: channel.systemImage, size: 20)
                Text(channel.title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                if channel == .awake && awake.isActive {
                    Circle()
                        .fill(theme.accentColor)
                        .frame(width: 7, height: 7)
                        .help(L("O Mac está sendo mantido acordado"))
                        .accessibilityLabel(L("O Mac está sendo mantido acordado"))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .listRowBackground(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? theme.accentColor.opacity(0.38) : .clear)
        )
    }

    private var settingsRow: some View {
        let isSelected = selection == .settings
        return Button {
            selection = .settings
        } label: {
            HStack(spacing: 10) {
                IconBadge(systemImage: Channel.settings.systemImage, size: 20)
                Text(Channel.settings.title)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isSelected ? theme.accentColor.opacity(0.38) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .padding(10)
    }

    private func isExpanded(_ groupID: String) -> Binding<Bool> {
        Binding(
            get: { expandedGroups.contains(groupID) },
            set: { expanded in
                if expanded { expandedGroups.insert(groupID) } else { expandedGroups.remove(groupID) }
            }
        )
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailContent: some View {
        switch selection {
        case .home: HomeView(navigate: { selection = $0 })
        case .junk: JunkView()
        case .large: LargeFilesView()
        case .duplicates: DuplicatesView()
        case .startup: StartupView()
        case .lens: LensView(openTrash: { selection = .trash })
        case .disks: DisksView()
        case .trash: TrashView()
        case .apps: AppsView()
        case .tuneUp: TuneUpView()
        case .protection: ProtectionView()
        case .openApps: OpenAppsView()
        case .powerSchedule: PowerScheduleView()
        case .awake: AwakeView()
        case .magicLid: MagicLidView()
        case .audio: AudioView()
        case .settings: SettingsView()
        case nil: ComingSoonView(title: "Nebula", message: L("Escolha um canal na barra lateral."))
        }
    }
}

/// What a nebula:// link asks for. Parsing is separate from doing, so it can
/// be checked without locking anything.
///
/// nebula://open/<channel>                 → shows that channel
/// nebula://lock/<mode>?c=<code>           → starts that lock
/// nebula://awake/off|forever|<min>?c=<code> → stops/starts Manter acordado
///
/// Without the right code (see `SharedStore.linkCode`), or with a value that
/// makes no sense, lock and awake only open their screen.
enum NebulaLink: Equatable {
    case ignore
    case open(Channel)
    case lock(LockMode)
    /// nil means no limit.
    case awakeStart(minutes: Int?)
    case awakeStop

    static let minutesRange = 1...1440

    static func parse(_ url: URL, code: String?) -> NebulaLink {
        guard url.scheme?.lowercased() == "nebula",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .ignore }
        let path = url.pathComponents.filter { $0 != "/" }
        let value = path.count == 1 ? path[0] : ""
        let codes = (parts.queryItems ?? []).filter { $0.name == "c" }
        let authorised = codes.count == 1 && SharedStore.isAuthorised(codes[0].value, expected: code)

        switch url.host {
        case "open":
            return Channel(rawValue: value).map(NebulaLink.open) ?? .ignore
        case "lock":
            guard authorised, let mode = LockMode(rawValue: value) else { return .open(.protection) }
            return .lock(mode)
        case "awake":
            guard authorised else { return .open(.awake) }
            if value == "off" { return .awakeStop }
            if value == "forever" { return .awakeStart(minutes: nil) }
            guard value.allSatisfy({ $0.isASCII && $0.isNumber }), let minutes = Int(value),
                  minutesRange.contains(minutes) else { return .open(.awake) }
            return .awakeStart(minutes: minutes)
        default:
            return .ignore
        }
    }
}

private extension View {
    /// The opt-in "glass on the main background" from Configurações/Tema —
    /// a real `glassEffect()` behind the whole content area, not a fake
    /// tinted blur. This is a deliberate, user-controlled exception to
    /// "don't glass large static backgrounds": the person using their own
    /// app asked for it explicitly, with a toggle and an intensity slider,
    /// not something imposed silently.
    @ViewBuilder
    func mainBackgroundGlass(enabled: Bool, tint: Color, intensity: Double) -> some View {
        if enabled {
            background {
                Rectangle()
                    .fill(.clear)
                    .glassEffect(.regular.tint(tint.opacity(intensity)), in: .rect)
            }
        } else {
            self
        }
    }
}
