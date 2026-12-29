import SwiftUI
import Combine

struct ProtectionView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var center = ProtectionCenter.shared
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            if center.isLocked {
                lockedView
            } else {
                idleView
            }
        }
        .channelToolbar(title: L("Bloqueios"), subtitle: L("Bloqueie teclado, mouse ou a tela enquanto limpa o Mac."))
        .onAppear {
            center.refreshPermission()
            center.accentColor = theme.accentColor
        }
        .onChange(of: theme.accentColor) { _, newValue in center.accentColor = newValue }
        // Coming back to Nebula already refreshes it; this is for granting it
        // with both windows side by side.
        .onReceive(timer) { _ in if !center.hasPermission { center.refreshPermission() } }
    }

    // MARK: - Idle

    private var idleView: some View {
        ChannelPage {
            if let notice = center.notice {
                NoticeCard(systemImage: "exclamationmark.triangle.fill", title: notice.title, detail: notice.detail) {
                    Button(L("Entendi")) { center.notice = nil }
                }
            }
            if !center.hasPermission {
                NoticeCard(systemImage: "lock.trianglebadge.exclamationmark",
                           title: L("Teclado e Mouse precisam de Acessibilidade"),
                           detail: L("Tela não precisa de nada, pode usar já.")) {
                    Button(L("Pedir permissão")) { center.requestAccessibilityPermission() }
                    Button(L("Abrir Ajustes")) { SystemSettings.openAccessibility() }
                }
            }

            SectionTitle(L("O que bloquear agora"))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 2), spacing: 14) {
                ForEach(LockMode.allCases) { modeCard($0) }
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Desbloquear sozinho")).font(.callout.weight(.semibold))
                        Text(center.autoUnlockEnabled ? L("Vale para todos os bloqueios.") : L("Desligado, mas no modo Geral o tempo vale sempre."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(L("Desbloquear sozinho"), isOn: $center.autoUnlockEnabled).labelsHidden().toggleStyle(.switch)
                }
                HStack(spacing: 12) {
                    Slider(value: $center.autoUnlockSeconds, in: LockPlan.secondsRange, step: 15)
                        .accessibilityLabel(L("Tempo para desbloquear"))
                    Text(Self.duration(center.autoUnlockSeconds))
                        .font(.callout.monospacedDigit().weight(.medium))
                        .frame(width: 84, alignment: .trailing)
                }
            }
            .nebulaCard()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(L("Para sair a qualquer momento")).font(.callout.weight(.semibold))
                    Spacer()
                    ForEach(["⌃", "⌥", "⌘", "esc"], id: \.self) { key in
                        Text(key)
                            .font(.callout.weight(.semibold))
                            .frame(minWidth: 30, minHeight: 28)
                            .padding(.horizontal, key.count > 1 ? 6 : 0)
                            .background(theme.surfaceCardHover, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Para sair a qualquer momento, aperte Control, Option, Command e Esc"))
                Text(L("O Mac também destrava ao dormir ou ao bloquear a sessão. Enquanto um campo de senha está ativo em algum app, o macOS não deixa bloquear o teclado; se isso acontecer, o Nebula avisa."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .nebulaCard()
        }
    }

    private static func duration(_ seconds: Double) -> String {
        let s = Int(seconds)
        if s < 60 { return "\(s) s" }
        return s % 60 == 0 ? "\(s / 60) min" : "\(s / 60) min \(s % 60) s"
    }

    private func modeCard(_ mode: LockMode) -> some View {
        let disabled = mode != .screen && !center.hasPermission
        return Button {
            center.lock(mode)
        } label: {
            HStack(spacing: 14) {
                IconBadge(systemImage: mode.systemImage, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.title).font(.headline)
                    Text(disabled ? L("Precisa de Acessibilidade") : mode.subtitle)
                        .font(.caption)
                        .foregroundStyle(disabled ? .orange : .secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(CardButtonStyle(padding: 16))
        .disabled(disabled)
    }

    // MARK: - Locked

    private var lockedView: some View {
        VStack(spacing: 18) {
            GlossyOrb(systemImage: "lock.fill", size: 96)
                .shadow(color: theme.accentColor.opacity(0.4), radius: 20)
            Text(LockPlan.title(center.active)).font(.title.bold())
            Text(center.statusText).font(.title3.monospacedDigit())
            Text(center.exitText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            if center.secureInputActive {
                Text(LockPlan.secureInputWarning)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            if LockPlan.offersButton(center.active) {
                Button {
                    center.unlockAll()
                } label: {
                    Label(L("Desbloquear"), systemImage: "lock.open.fill")
                        .font(.headline)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.escape, modifiers: [])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
