import SwiftUI

struct SettingsView: View {
    static let windowWidth: CGFloat = 456
    private static let toggleColumnWidth: CGFloat = 62

    @EnvironmentObject private var model: UsageModel
    @EnvironmentObject private var updater: AppUpdater
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @StateObject private var launchAtLogin: LaunchAtLoginModel

    init(launchAtLogin: LaunchAtLoginModel? = nil) {
        _launchAtLogin = StateObject(wrappedValue: launchAtLogin ?? LaunchAtLoginModel())
    }

    var body: some View {
        Form {
            Section {
                ForEach(LimitBucket.Provider.allCases) { provider in
                    HStack(spacing: 10) {
                        SettingsProviderIcon(provider: provider)

                        Text(provider.title)
                            .font(AppTheme.font(size: 13, weight: .medium))

                        Spacer(minLength: 8)

                        HStack(spacing: 6) {
                            Toggle("", isOn: popoverVisibility(for: provider))
                                .labelsHidden()
                                .disabled(!model.canHideFromPopover(provider))
                                .accessibilityLabel("Show \(provider.title) in the popover")
                                .accessibilityHint(popoverHint(for: provider))
                                .frame(width: Self.toggleColumnWidth, alignment: .center)

                            Toggle("", isOn: menuBarVisibility(for: provider))
                                .labelsHidden()
                                .disabled(!model.canHideFromMenuBar(provider))
                                .accessibilityLabel("Show \(provider.title) in the menu bar")
                                .accessibilityHint(menuBarHint(for: provider))
                                .frame(width: Self.toggleColumnWidth, alignment: .center)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 1)
                }
            } header: {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    SettingsSectionHeader(title: "Tracked plans")

                    HStack(spacing: 6) {
                        Text("Popover")
                            .frame(width: Self.toggleColumnWidth, alignment: .center)
                        Text("Menu bar")
                            .frame(width: Self.toggleColumnWidth, alignment: .center)
                    }
                    .font(AppTheme.font(size: 10.5, weight: .medium))
                    .appSecondaryLabelStyle()
                    .padding(.trailing, 3)
                }
            } footer: {
                Text("Enabled popover plans refresh in the background. Choose which ones also appear in the menu bar.")
                    .font(AppTheme.font(size: 11))
                    .appSecondaryLabelStyle()
            }

            NotificationSettingsSection()

            Section {
                HStack(spacing: 10) {
                    SettingsSymbolIcon(systemName: "power")

                    Text("Launch at login")
                        .font(AppTheme.font(size: 13, weight: .medium))

                    Spacer(minLength: 8)

                    Toggle("", isOn: launchAtLoginBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .accessibilityLabel("Launch at login")
                        .accessibilityHint(launchAtLogin.accessibilityHint)
                }
                .padding(.vertical, 1)

                if launchAtLogin.status == .requiresApproval {
                    HStack(spacing: 10) {
                        Spacer()

                        AppBorderedButton(title: "Open Login Items…") {
                            launchAtLogin.openLoginItemsSettings()
                        }
                    }
                }
            } header: {
                SettingsSectionHeader(title: "General")
            } footer: {
                if let footer = launchAtLogin.footer {
                    Text(footer)
                        .font(AppTheme.font(size: 11))
                        .appSecondaryLabelStyle()
                }
            }

            Section {
                HStack(alignment: .center, spacing: 10) {
                    SettingsSymbolIcon(systemName: "arrow.triangle.2.circlepath")

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Version \(updater.currentVersion)")
                            .font(AppTheme.font(size: 13, weight: .medium))
                            .monospacedDigit()
                        if let statusLine = updater.statusLine {
                            Text(statusLine)
                                .font(AppTheme.font(size: 11))
                                .foregroundStyle(statusColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 8)

                    AppBorderedButton(title: updater.buttonTitle) {
                        updater.performButtonAction()
                    }
                    .disabled(updater.isBusy)
                }
                .padding(.vertical, 1)

                if let notes = updater.availableRelease?.displayNotes {
                    Text(notes)
                        .font(AppTheme.font(size: 11))
                        .appSecondaryLabelStyle()
                        .textSelection(.enabled)
                        .lineLimit(8)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(
                            AppTheme.cardFill(
                                colorScheme: colorScheme,
                                contrast: colorSchemeContrast
                            ),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                }

                HStack(spacing: 10) {
                    SettingsSymbolIcon(systemName: "clock")

                    Text("Check automatically")
                        .font(AppTheme.font(size: 13, weight: .medium))

                    Spacer(minLength: 8)

                    Toggle("", isOn: $updater.automaticallyChecks)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .accessibilityLabel("Check automatically")
                }
                .padding(.vertical, 1)

                HStack(spacing: 10) {
                    SettingsSymbolIcon(systemName: "arrow.down.circle")

                    Text("Install automatically")
                        .font(AppTheme.font(size: 13, weight: .medium))

                    Spacer(minLength: 8)

                    Toggle("", isOn: $updater.automaticallyInstalls)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .accessibilityLabel("Install automatically")
                }
                .padding(.vertical, 1)
            } header: {
                SettingsSectionHeader(title: "Updates")
            }

            Section {
                HStack(alignment: .center, spacing: 10) {
                    SettingsSymbolIcon(systemName: "link")

                    VStack(alignment: .leading, spacing: 2) {
                        Text("GitHub")
                            .font(AppTheme.font(size: 13, weight: .medium))
                        Text("\(AppDistribution.githubOwner)/\(AppDistribution.githubRepo)")
                            .font(AppTheme.font(size: 11))
                            .appSecondaryLabelStyle()
                    }

                    Spacer(minLength: 8)

                    AppBorderedButton(title: "Open") {
                        openURL(AppDistribution.repositoryURL)
                    }
                    .accessibilityLabel("Open GitHub repository")
                }
                .padding(.vertical, 1)
            } header: {
                SettingsSectionHeader(title: "About")
            }
        }
        .formStyle(.grouped)
        .frame(width: Self.windowWidth)
        .environment(\.font, AppTheme.font(size: 13))
        .background(SettingsWindowSpacePin())
        .onAppear {
            launchAtLogin.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                launchAtLogin.refresh()
            }
        }
    }

    private var statusColor: Color {
        switch updater.state {
        case .failed:
            return .orange
        case .available:
            return .accentColor
        default:
            return .secondary
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin.isEnabled },
            set: { launchAtLogin.setEnabled($0) }
        )
    }

    private func popoverVisibility(for provider: LimitBucket.Provider) -> Binding<Bool> {
        Binding(
            get: { model.isVisibleInPopover(provider) },
            set: { model.setVisibleInPopover(provider, visible: $0) }
        )
    }

    private func menuBarVisibility(for provider: LimitBucket.Provider) -> Binding<Bool> {
        Binding(
            get: { model.isVisibleInMenuBar(provider) },
            set: { model.setVisibleInMenuBar(provider, visible: $0) }
        )
    }

    private func popoverHint(for provider: LimitBucket.Provider) -> String {
        model.canHideFromPopover(provider)
            ? "Show and refresh \(provider.title) in the popover"
            : "At least one plan must stay in the menu bar"
    }

    private func menuBarHint(for provider: LimitBucket.Provider) -> String {
        model.canHideFromMenuBar(provider)
            ? "Show \(provider.title) in the menu bar"
            : "At least one plan must stay in the menu bar"
    }
}

private struct SettingsIconTile<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(
                    AppTheme.inkOverlay(
                        colorScheme: colorScheme,
                        contrast: colorSchemeContrast,
                        standardOpacity: 0.055
                    )
                )
            content()
        }
        .frame(width: 24, height: 24)
    }
}

private struct SettingsProviderIcon: View {
    let provider: LimitBucket.Provider

    var body: some View {
        SettingsIconTile {
            if let image = AppTheme.logo(for: provider) {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.template)
                    .interpolation(.high)
                    .frame(width: 14, height: 14)
                    .foregroundStyle(.primary.opacity(0.85))
            } else {
                Image(systemName: "circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SettingsSymbolIcon: View {
    let systemName: String
    var tint: Color? = nil

    var body: some View {
        SettingsIconTile {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint ?? .secondary)
        }
    }
}
