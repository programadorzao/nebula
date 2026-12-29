import SwiftUI

/// The "Geral" switches, and free-form control over everything visually
/// tunable in the app: accent
/// color, dark/light/system, whether the main content area carries its own
/// glass backdrop, and how strong the glass and the ambient background are.
/// Every visual control writes straight to `ThemeSettings`, so the whole app
/// re-renders live as you drag — no "Apply" button, no relaunch.
struct SettingsView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var loginItem = LoginItem.shared
    @AppStorage(MenuBarSetting.key) private var showInMenuBar = true
    @State private var showResetConfirm = false

    var body: some View {
        ChannelPage {
                general

                section("Cor de destaque") {
                    HStack {
                        ColorPicker("Cor de destaque", selection: $theme.accentColor, supportsOpacity: false)
                            .labelsHidden()
                        Text("Usada na sidebar, nos botões e no fundo ambiente.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        presetSwatch(Color(hex: 0x7724FD), label: "Violeta")
                        presetSwatch(Color(hex: 0x2E8B8B), label: "Petróleo")
                        presetSwatch(Color(hex: 0xE0527A), label: "Rosa")
                        presetSwatch(Color(hex: 0xD98A2B), label: "Âmbar")
                    }
                }

                section("Aparência") {
                    Picker("Esquema de cores", selection: $theme.colorSchemeOption) {
                        ForEach(ColorSchemeOption.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 360)
                }

                section("Vidro no fundo principal") {
                    switchRow("Aplicar vidro por trás do conteúdo", isOn: $theme.glassOnBackground,
                              detail: "Um painel translúcido de verdade (Liquid Glass) na área de conteúdo, em vez de só o fundo ambiente.")

                    if theme.glassOnBackground {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Intensidade do vidro: \(Int(theme.glassIntensity * 100))%")
                                .font(.caption)
                            Slider(value: $theme.glassIntensity, in: 0...1)
                                .frame(maxWidth: 360)
                        }
                        .padding(.top, 4)
                    }
                }

                section("Fundo ambiente") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Intensidade das manchas desfocadas: \(Int(theme.ambientIntensity * 100))%")
                            .font(.caption)
                        Slider(value: $theme.ambientIntensity, in: 0...1)
                            .frame(maxWidth: 360)
                    }
                }

                section("Vidro da área de trabalho") {
                    switchRow("Deixar o fundo real da área de trabalho aparecer", isOn: $theme.desktopVibrancy,
                              detail: "O que estiver atrás da janela aparece borrado através dela, igual nos widgets do sistema.")

                    if theme.desktopVibrancy {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Transparência: \(Int(theme.backgroundTransparency * 100))%")
                                .font(.caption)
                            Slider(value: $theme.backgroundTransparency, in: 0...1)
                                .frame(maxWidth: 360)
                            Text("Controle direto, sem piso mínimo: no máximo, o verniz colorido quase some e só sobra o vidro real da área de trabalho.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                    }
                }

                Button("Restaurar padrão") { showResetConfirm = true }
                    // .bordered reads as barely-visible gray-on-violet here —
                    // same destructive-but-prominent style already used by
                    // "Remover"/"Esvaziar Lixeira" elsewhere in the app.
                    .buttonStyle(.glassProminent)
                    .tint(.red)
                    .padding(.top, 8)
        }
        .channelToolbar(title: "Configurações", subtitle: "Ajuste o Nebula do seu jeito.")
        .confirmationDialog("Restaurar as configurações de visual para o padrão?", isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button("Restaurar", role: .destructive) { theme.resetToDefaults() }
            Button("Cancelar", role: .cancel) {}
        }
    }

    private var general: some View {
        section("Geral") {
            switchRow("Mostrar na barra de menus", isOn: $showInMenuBar,
                      detail: "Manter acordado, bloqueios, próximo agendamento e espaço livre, mesmo com a janela fechada.")
            Divider()
            switchRow("Abrir ao iniciar o Mac", isOn: Binding(get: { loginItem.state.isRegistered }, set: { loginItem.set($0) }),
                      detail: showInMenuBar ? "Abre só na barra de menus, sem a janela." : "Abre com a janela, porque a barra de menus está desligada.")

            if loginItem.state == .needsApproval {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("O macOS está impedindo. Ligue o Nebula na lista de Itens de Início.").font(.callout)
                    Button("Abrir Itens de Início") { loginItem.openSettings() }
                }
            }
            if let problem = loginItem.problem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear { loginItem.refresh() }
        // Coming back from Ajustes, where it may have changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in loginItem.refresh() }
    }

    private func switchRow(_ title: String, isOn: Binding<Bool>, detail: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                // Without this, clicking it makes it the window's first
                // responder and AppKit scrolls the page up to it.
                .focusable(false)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title)
            content()
        }
        .nebulaCard()
    }

    private func presetSwatch(_ color: Color, label: String) -> some View {
        Button {
            theme.accentColor = color
        } label: {
            Circle()
                .fill(color)
                .frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
                .padding(3)
                .overlay {
                    if NSColor(color).isClose(to: NSColor(theme.accentColor)) { Circle().strokeBorder(Color.primary.opacity(0.8), lineWidth: 2) }
                }
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private extension NSColor {
    /// Same color, give or take what saving and loading it rounds off.
    func isClose(to other: NSColor) -> Bool {
        guard let a = usingColorSpace(.sRGB), let b = other.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.01 && abs(a.greenComponent - b.greenComponent) < 0.01 && abs(a.blueComponent - b.blueComponent) < 0.01
    }
}
