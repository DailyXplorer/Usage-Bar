import SwiftUI

struct NotificationSettingsSection: View {
    static let deniedMessage = "Notifications are off for Usage Bar in System Settings."

    @EnvironmentObject private var alerts: UsageAlertCenter
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            HStack(spacing: 10) {
                SettingsSymbolIcon(systemName: "bell")

                Text("Notify when a limit runs low")
                    .font(AppTheme.font(size: 13, weight: .medium))

                Spacer(minLength: 8)

                Toggle("", isOn: $alerts.preferences.warnsWhenLow)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel("Notify when a limit runs low")
            }
            .padding(.vertical, 1)

            HStack(spacing: 10) {
                SettingsSymbolIcon(systemName: "gauge.with.needle")

                Text("Warn at")
                    .font(AppTheme.font(size: 13, weight: .medium))

                Spacer(minLength: 8)

                Picker("Warn at", selection: $alerts.preferences.warnAtPercentLeft) {
                    ForEach(UsageAlertPreferences.warnAtChoices, id: \.self) { percent in
                        Text("\(percent)% left")
                            .monospacedDigit()
                            .tag(percent)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .font(AppTheme.font(size: 12))
                .fixedSize()
            }
            .disabled(!alerts.preferences.warnsWhenLow)
            .opacity(alerts.preferences.warnsWhenLow ? 1 : 0.45)
            .padding(.vertical, 1)

            HStack(spacing: 10) {
                SettingsSymbolIcon(systemName: "arrow.counterclockwise")

                Text("Notify when a limit resets")
                    .font(AppTheme.font(size: 13, weight: .medium))

                Spacer(minLength: 8)

                Toggle("", isOn: $alerts.preferences.notifiesOnReset)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel("Notify when a limit resets")
            }
            .padding(.vertical, 1)

            if alerts.permission == .denied {
                HStack(alignment: .center, spacing: 10) {
                    SettingsSymbolIcon(systemName: "exclamationmark.triangle.fill", tint: .orange)

                    Text(Self.deniedMessage)
                        .font(AppTheme.font(size: 11.5))
                        .appSecondaryLabelStyle()
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    AppBorderedButton(title: "Open System Settings") {
                        alerts.openNotificationSettings()
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            SettingsSectionHeader(title: "Notifications")
        }
        .task {
            await alerts.refreshPermission()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await alerts.refreshPermission() }
            }
        }
    }
}
