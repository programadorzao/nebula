import SwiftUI

@MainActor
final class TuneUpViewModel: ObservableObject {
    @Published var statuses: [TuneUpTaskID: TuneUpTaskStatus] = [:]

    func run(_ task: TuneUpTaskID) {
        statuses[task] = .running
        Task.detached(priority: .userInitiated) {
            let result = TuneUpRunner.run(task)
            await MainActor.run { self.statuses[task] = result }
        }
    }
}

struct TuneUpView: View {
    @StateObject private var model = TuneUpViewModel()
    @State private var asking: TuneUpTaskID?

    var body: some View {
        ChannelPage {
            group(L("Busca e internet"), [.reindexSpotlight, .flushDNS])
            group(L("Aparência e menus"), [.resetQuickLook, .rebuildLaunchServices, .rebuildFonts])
            group(L("Disco e memória"), [.verifyDisk, .deleteSnapshots, .freeMemory])
        }
        .channelToolbar(title: "Tune-up", subtitle: L("Ajustes avulsos para quando o Mac começa a se comportar estranho."))
        .confirmationDialog(
            asking?.confirmation?.title ?? "",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            titleVisibility: .visible,
            presenting: asking
        ) { task in
            Button(task.confirmation?.button ?? L("Rodar"), role: .destructive) { model.run(task) }
            Button(L("Cancelar"), role: .cancel) {}
        } message: { task in
            Text(task.confirmation?.message ?? "")
        }
    }

    private func group(_ title: String, _ tasks: [TuneUpTaskID]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title)
            VStack(spacing: 0) {
                ForEach(tasks) { task in
                    row(task)
                    if task != tasks.last { Divider().padding(.leading, 48) }
                }
            }
            .padding(.vertical, 4)
            .nebulaCard(padding: 0)
        }
    }

    private func row(_ task: TuneUpTaskID) -> some View {
        HStack(alignment: .center, spacing: 14) {
            IconBadge(systemImage: task.icon, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(task.name).font(.callout.weight(.semibold))
                    if task.needsAdmin {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
                            .help(L("Vai pedir sua senha de administrador"))
                            .accessibilityLabel(L("Pede senha de administrador"))
                    }
                }
                Text(task.purpose).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                statusView(for: task)
            }
            Spacer(minLength: 12)
            runButton(for: task)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func statusView(for task: TuneUpTaskID) -> some View {
        switch model.statuses[task] {
        case .success(let message):
            Label(message, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
        case .failure(let message):
            Label(message, systemImage: "xmark.circle.fill").font(.caption).foregroundStyle(.red)
        case .cancelled:
            Label(L("Cancelado. Nada foi feito."), systemImage: "minus.circle").font(.caption).foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }

    private func runButton(for task: TuneUpTaskID) -> some View {
        Group {
            if model.statuses[task] == .running {
                ProgressView().controlSize(.small)
            } else {
                Button(L("Rodar")) {
                    if task.confirmation == nil { model.run(task) } else { asking = task }
                }
                    .buttonStyle(.bordered)
            }
        }
    }
}
