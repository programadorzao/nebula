import SwiftUI

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var volumes: [DiskVolume] = []
    /// nil while it is still being measured.
    @Published var trash: TrashInfo?

    private let disksScanner = DisksScanner()
    private let trashManager = TrashManager()

    func load() async {
        async let v = disksScanner.scan()
        async let t = trashManager.scan()
        volumes = await v
        trash = await t
    }

    var trashText: String {
        guard let trash else { return "Medindo…" }
        return trash.hasAccess ? ByteFormat.string(trash.totalSize) : "Sem permissão para ver"
    }
}

/// Short sentences for the Energia and Bloqueios cards.
enum HomeText {
    /// "hoje às 23:00", "amanhã às 07:30", "sexta às 09:00", "04/01 às 09:00".
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.weekday, .day, .month, .hour, .minute], from: date)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day: String
        switch days {
        case 0: day = "hoje"
        case 1: day = "amanhã"
        case 2...6: day = Weekday(calendarWeekday: parts.weekday ?? 1).fullTitle.lowercased()
        default: day = String(format: "%02d/%02d", parts.day ?? 0, parts.month ?? 0)
        }
        return "\(day) às \(time)"
    }

    static func awake(isActive: Bool, endsAt: Date?, now: Date = Date()) -> String {
        guard isActive else { return "Desligado" }
        guard let endsAt else { return "Ligado, sem limite" }
        return "Ligado até \(when(endsAt, now: now))"
    }

    static func nextEvent(_ event: (kind: PowerEventKind, date: Date)?, now: Date = Date()) -> String {
        guard let event else { return "Nada agendado" }
        return "\(event.kind.title) \(when(event.date, now: now))"
    }

    static func locks(_ active: Set<LockComponent>) -> String {
        let names = [(LockComponent.keyboard, "teclado"), (.mouse, "mouse"), (.screen, "tela")]
            .filter { active.contains($0.0) }.map(\.1)
        return names.isEmpty ? "Nada bloqueado" : "Bloqueado: " + names.joined(separator: ", ")
    }
}

struct HomeView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @StateObject private var model = HomeViewModel()
    @ObservedObject private var junk = JunkStore.shared
    @ObservedObject private var awake = AwakeController.shared
    @ObservedObject private var magicLid = MagicLidController.shared
    @ObservedObject private var protection = ProtectionCenter.shared
    let navigate: (Channel) -> Void

    private var startupVolume: DiskVolume? { model.volumes.first { $0.isInternal } }

    var body: some View {
        ChannelPage {
            scanHero

            Grid(horizontalSpacing: 14, verticalSpacing: 14) {
                GridRow {
                    diskCard
                    energyCard
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            SectionTitle("Liberar espaço").padding(.top, 6)
            tiles([
                (.junk, junkText),
                (.trash, model.trashText),
                (.large, "O que mais ocupa e está parado"),
                (.duplicates, "Arquivos com o mesmo conteúdo"),
                (.apps, "Remover um app e suas sobras"),
                (.lens, "Navegar pasta a pasta"),
            ])

            SectionTitle("Cuidar do Mac").padding(.top, 6)
            tiles(columns: 2, [
                (.openApps, "O que está pesando, e como fechar"),
                (.protection, HomeText.locks(protection.active)),
                (.startup, "O que abre junto com o Mac"),
                (.tuneUp, "Ajustes para quando algo está estranho"),
            ])
        }
        .task { await model.load() }
    }

    private var junkText: String {
        if junk.isScanning { return "Escaneando…" }
        guard junk.scannedAt != nil else { return "Caches e temporários" }
        let totals = junk.totals
        if totals.selected > 0 { return "\(ByteFormat.string(totals.selected)) para limpar" }
        return totals.others > 0 ? "\(ByteFormat.string(totals.others)) para escolher" : "Nada para limpar"
    }

    // MARK: - Hero / Smart Scan

    private var scanHero: some View {
        let totals = junk.totals
        let isDone = junk.scannedAt != nil
        return HeroCard(
            eyebrow: "Scan inteligente",
            title: junk.isScanning ? "Escaneando o Mac…"
                : !isDone ? "Quanto lixo tem no Mac?"
                : totals.selected > 0 ? "\(ByteFormat.string(totals.selected)) de lixo"
                : totals.others > 0 ? "Nada selecionado" : "Tudo limpo",
            details: heroDetails(totals, isDone: isDone)
        ) {
            if junk.isScanning {
                ScanningOrbView(size: 76)
            } else {
                GlossyOrb(systemImage: isDone ? "checkmark" : "sparkles", size: 76)
            }
        } trailing: {
            VStack(alignment: .trailing, spacing: 10) {
                if junk.isScanning {
                    Text("\(junk.scanStep) de \(junk.scanTotal)")
                        .font(.callout.monospacedDigit().weight(.medium)).foregroundStyle(.white)
                    Button("Cancelar") { junk.cancelScan() }
                        .buttonStyle(HeroButtonStyle(prominent: false))
                        .keyboardShortcut(.cancelAction)
                } else if isDone {
                    if totals.selected > 0 || totals.others > 0 {
                        Button("Revisar e limpar") { navigate(.junk) }.buttonStyle(HeroButtonStyle())
                    }
                    Button("Escanear de novo") { junk.startScan() }.buttonStyle(HeroButtonStyle(prominent: false))
                } else {
                    Button("Escanear agora") { junk.startScan() }.buttonStyle(HeroButtonStyle())
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: junk.isScanning)
    }

    private func heroDetails(_ totals: (selected: Int64, others: Int64), isDone: Bool) -> [String] {
        if junk.isScanning { return [junk.scanningCategory ?? "Começando…", "Só lendo o disco. Nada é apagado."] }
        guard isDone else { return ["Procura caches, restos e temporários. Nada sai do Mac até você revisar."] }
        var lines: [String] = []
        if totals.selected > 0 { lines.append("Já selecionado. Revise antes de limpar.") }
        if totals.others > 0 { lines.append("Mais \(ByteFormat.string(totals.others)) para você escolher item por item.") }
        return lines.isEmpty ? ["Nenhum lixo do sistema encontrado."] : lines
    }

    // MARK: - Disk and energy

    private var diskCard: some View {
        Button { navigate(.disks) } label: {
            HStack(spacing: 18) {
                UsageRing(fraction: startupVolume?.space.usedFraction ?? 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(startupVolume?.name ?? "Disco").font(.subheadline.weight(.semibold))
                    if let space = startupVolume?.space {
                        Text("\(ByteFormat.string(space.free)) livres")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Text("de \(ByteFormat.string(space.total))").font(.caption).foregroundStyle(.secondary)
                        if space.hasNotablePurgeable {
                            Text("\(ByteFormat.string(space.purgeable)) o macOS libera quando precisar")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text("Medindo…").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
        .buttonStyle(CardButtonStyle(padding: 18))
    }

    /// One row for each channel of "Energia e telas".
    private var energyCard: some View {
        // Every minute, so "próximo" never shows an event already past.
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 12) {
                energyRow(.awake, isOn: awake.isActive,
                          detail: HomeText.awake(isActive: awake.isActive, endsAt: awake.endsAt, now: context.date))
                Divider()
                energyRow(.powerSchedule, isOn: false, detail: HomeText.nextEvent(
                    SharedStore.upcomingEvents(from: SharedStore.appliedRules(), skipping: SharedStore.appliedSkips(), after: context.date).first, now: context.date))
                Divider()
                energyRow(.magicLid, isOn: magicLid.isOn, detail: magicLid.isOn ? "Ligada" : "Desligada")
            }
            .frame(maxHeight: .infinity)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(CardSurface())
    }

    private func energyRow(_ channel: Channel, isOn: Bool, detail: String) -> some View {
        Button { navigate(channel) } label: {
            HStack(spacing: 12) {
                IconBadge(systemImage: channel.systemImage, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(channel.title).font(.subheadline.weight(.semibold))
                        if isOn { StatusPill(text: "ligado", tint: .green) }
                    }
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tools

    private func tiles(columns: Int = 3, _ channels: [(channel: Channel, detail: String)]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), spacing: 14) {
            ForEach(channels, id: \.channel) { item in
                Button { navigate(item.channel) } label: {
                    HStack(spacing: 12) {
                        IconBadge(systemImage: item.channel.systemImage, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.channel.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(CardButtonStyle())
            }
        }
    }
}
