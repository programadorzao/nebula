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
    @State private var language = Language.choice

    var body: some View {
        ChannelPage {
                general

                section(L("Cor de destaque")) {
                    HStack {
                        ColorPicker(L("Cor de destaque"), selection: $theme.accentColor, supportsOpacity: false)
                            .labelsHidden()
                        Text(L("Usada na sidebar, nos botões e no fundo ambiente."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        presetSwatch(Color(hex: 0x7724FD), label: L("Violeta"))
                        presetSwatch(Color(hex: 0x2E8B8B), label: L("Petróleo"))
                        presetSwatch(Color(hex: 0xE0527A), label: L("Rosa"))
                        presetSwatch(Color(hex: 0xD98A2B), label: L("Âmbar"))
                    }
                }

                section(L("Aparência")) {
                    Picker(L("Esquema de cores"), selection: $theme.colorSchemeOption) {
                        ForEach(ColorSchemeOption.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    // It never gets narrower than its texts: a smaller frame
                    // makes it stick out on both sides of the card.
                    .fixedSize()
                    // Made again in another language: it keeps the old width.
                    .id(Language.current)
                }

                section(L("Vidro no fundo principal")) {
                    switchRow(L("Aplicar vidro por trás do conteúdo"), isOn: $theme.glassOnBackground,
                              detail: L("Um painel translúcido de verdade (Liquid Glass) na área de conteúdo, em vez de só o fundo ambiente."))

                    if theme.glassOnBackground {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Intensidade do vidro: \(Int(theme.glassIntensity * 100))%"))
                                .font(.caption)
                            Slider(value: $theme.glassIntensity, in: 0...1)
                                .frame(maxWidth: 360)
                        }
                        .padding(.top, 4)
                    }
                }

                section(L("Fundo ambiente")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Intensidade das manchas desfocadas: \(Int(theme.ambientIntensity * 100))%"))
                            .font(.caption)
                        Slider(value: $theme.ambientIntensity, in: 0...1)
                            .frame(maxWidth: 360)
                    }
                }

                section(L("Vidro da área de trabalho")) {
                    switchRow(L("Deixar o fundo real da área de trabalho aparecer"), isOn: $theme.desktopVibrancy,
                              detail: L("O que estiver atrás da janela aparece borrado através dela, igual nos widgets do sistema."))

                    if theme.desktopVibrancy {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Transparência: \(Int(theme.backgroundTransparency * 100))%"))
                                .font(.caption)
                            Slider(value: $theme.backgroundTransparency, in: 0...1)
                                .frame(maxWidth: 360)
                            Text(L("Controle direto, sem piso mínimo: no máximo, o verniz colorido quase some e só sobra o vidro real da área de trabalho."))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                    }
                }

                Button(L("Restaurar padrão")) { showResetConfirm = true }
                    // .bordered reads as barely-visible gray-on-violet here —
                    // same destructive-but-prominent style already used by
                    // "Remover"/"Esvaziar Lixeira" elsewhere in the app.
                    .buttonStyle(.glassProminent)
                    .tint(.red)
                    .padding(.top, 8)
        }
        .channelToolbar(title: L("Configurações"), subtitle: L("Ajuste o Nebula do seu jeito."))
        .confirmationDialog(L("Restaurar as configurações de visual para o padrão?"), isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button(L("Restaurar"), role: .destructive) { theme.resetToDefaults() }
            Button(L("Cancelar"), role: .cancel) {}
        }
    }

    private var general: some View {
        section(L("Geral", in: "ajustes")) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Idioma")).font(.callout.weight(.medium))
                    Text(L("Automático usa o idioma do Mac: português ou, em qualquer outro, inglês."))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Picker(L("Idioma"), selection: $language) {
                    Text(L("Automático")).tag(Language?.none)
                    ForEach(Language.allCases) { Text($0.name).tag(Language?.some($0)) }
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: language) { _, chosen in AppLanguage.choose(chosen) }
            }
            Divider()
            switchRow(L("Mostrar na barra de menus"), isOn: $showInMenuBar,
                      detail: L("Manter acordado, bloqueios, próximo agendamento e espaço livre, mesmo com a janela fechada."))
            Divider()
            switchRow(L("Abrir ao iniciar o Mac"), isOn: Binding(get: { loginItem.state.isRegistered }, set: { loginItem.set($0) }),
                      detail: showInMenuBar ? L("Abre só na barra de menus, sem a janela.") : L("Abre com a janela, porque a barra de menus está desligada."))

            if loginItem.state == .needsApproval {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(L("O macOS está impedindo. Ligue o Nebula na lista de Itens de Início.")).font(.callout)
                    Button(L("Abrir Itens de Início")) { loginItem.openSettings() }
                }
            }
            if let problem = loginItem.problem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear {
            loginItem.refresh()
            language = Language.choice
        }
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
