import AppKit
import Combine
import SwiftUI

struct SettingsView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        TabView {
            Group {
                if controller.canPost {
                    EarPodsMappingsView(controller: controller)
                } else {
                    OnboardingView(controller: controller)
                }
            }
            .tabItem { Label("Controls", systemImage: "slider.horizontal.3") }

            PrivacyView()
                .tabItem { Label("Privacy", systemImage: "lock.shield") }
        }
        .frame(width: 560, height: 405)
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            controller.refreshPermissions()
            controller.restartCapture()
        }
    }
}

private struct PrivacyView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Private by design", systemImage: "lock.shield.fill")
                .font(.title2.bold())
                .foregroundStyle(.tint)
            Text("EarKey works entirely on your Mac.")
                .font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                privacyRow(
                    "No network connection",
                    "EarKey has no account, analytics, advertising, or remote service."
                )
                privacyRow(
                    "No keyboard monitoring",
                    "EarKey reads only supported wired headset controls. It does not inspect normal keyboard input."
                )
                privacyRow(
                    "Mappings stay on your Mac",
                    "Your selected shortcuts are stored locally in EarKey's app container."
                )
                privacyRow(
                    "Accessibility is opt-in",
                    "This permission lets EarKey send the shortcuts you choose."
                )
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func privacyRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct OnboardingView: View {
    @ObservedObject var controller: AppController
    private let permissionTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle().fill(.blue.gradient).frame(width: 92, height: 92)
                RemoteBadgeIcon()
            }
            VStack(spacing: 8) {
                Text("Welcome to EarKey").font(.largeTitle.bold())
                Text("Use the three buttons on your wired headset remote\nto trigger any keyboard shortcut.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                Label("Accessibility lets EarKey send your chosen shortcuts.", systemImage: "keyboard")
                Label("EarKey only listens to supported wired remote controls.", systemImage: "lock.shield")
            }
            .font(.callout)
            VStack(spacing: 10) {
                Text("In System Settings, switch EarKey on.\nEarKey will continue automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Open Accessibility Settings") { controller.requestPermissions() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
        .padding(44)
        .onReceive(permissionTimer) { _ in controller.pollPermissions() }
    }
}

private struct RemoteBadgeIcon: View {
    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(.white).frame(width: 3, height: 9)
            RoundedRectangle(cornerRadius: 5)
                .stroke(.white, lineWidth: 2.5)
                .frame(width: 22, height: 42)
                .overlay {
                    VStack(spacing: 4) {
                        Image(systemName: "plus")
                        Circle().fill(.white).frame(width: 3.5, height: 3.5)
                        Image(systemName: "minus")
                    }
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.white)
                }
            Capsule().fill(.white).frame(width: 3, height: 9)
        }
        .accessibilityHidden(true)
    }
}

private struct EarPodsMappingsView: View {
    @ObservedObject var controller: AppController

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                EarPodsIllustration(
                    isConnected: controller.isAnyRemoteConnected,
                    isReady: controller.analogConnectionState == .readyUnknown
                )
                    .frame(width: 160, height: 330)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Remote buttons").font(.title2.bold())
                    Text("Choose what each button should send.")
                        .foregroundStyle(.secondary)
                    ForEach(AppController.remoteControls, id: \.self) { control in
                        MappingControlRow(controller: controller, control: control)
                    }
                    if !controller.isAnyRemoteConnected {
                        Label("No wired remote is connected.", systemImage: "cable.connector")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Label("Changes are saved automatically", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 24)
            }
            .padding(.horizontal, 22)
        }
    }

}

private struct MappingControlRow: View {
    @ObservedObject var controller: AppController
    let control: HIDControl
    @State private var showingCustomShortcut = false

    private var rule: MappingRule? { controller.mapping(for: control) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(title, systemImage: icon).font(.headline)
                Spacer()
            }
            HStack(spacing: 8) {
                Picker("Action", selection: actionBinding) {
                    Text("Not set").tag(MappingChoice.notSet)
                    ForEach(StarterMapping.allCases) { starter in
                        Text("\(starter.title) — \(starter.detail)")
                            .tag(MappingChoice.example(starter))
                    }
                    Divider()
                    if rule != nil {
                        Text(customActionTitle).tag(MappingChoice.custom)
                    }
                    Text(rule == nil ? "Custom…" : "Edit custom…")
                        .tag(MappingChoice.editCustom)
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
                if case .custom = selectedAction {
                    Picker("Activation", selection: modeBinding) {
                        Text("Tap").tag(MappingMode.oneShot)
                        Text("While Held").tag(MappingMode.holdThrough)
                    }
                    .labelsHidden()
                    .frame(width: 112)
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        .sheet(isPresented: $showingCustomShortcut) {
            CustomShortcutSheet(controller: controller, control: control)
        }
    }

    private var actionBinding: Binding<MappingChoice> {
        Binding(
            get: { selectedAction },
            set: { choice in
                switch choice {
                case .notSet:
                    controller.setRemoteMapping(
                        control: control,
                        shortcut: KeyboardShortcut(keyCode: nil, modifiers: [], keyName: nil),
                        mode: .oneShot
                    )
                case .example(let starter):
                    controller.applyStarterMapping(starter, to: control)
                case .custom:
                    break
                case .editCustom:
                    showingCustomShortcut = true
                }
            }
        )
    }

    private var selectedAction: MappingChoice {
        guard rule != nil else { return .notSet }
        if let starter = controller.starterMapping(for: control) {
            return .example(starter)
        }
        return .custom
    }

    private var shortcutBinding: Binding<KeyboardShortcut> {
        Binding(
            get: { rule?.shortcut ?? KeyboardShortcut(keyCode: nil, modifiers: [], keyName: nil) },
            set: { controller.setRemoteMapping(control: control, shortcut: $0, mode: rule?.mode ?? .oneShot) }
        )
    }

    private var customActionTitle: String {
        "Custom — \(rule?.shortcut.displayName ?? "Not set")"
    }

    private var modeBinding: Binding<MappingMode> {
        Binding(
            get: { rule?.mode ?? .oneShot },
            set: { mode in
                guard let shortcut = rule?.shortcut else { return }
                controller.setRemoteMapping(control: control, shortcut: shortcut, mode: mode)
            }
        )
    }

    private var title: String {
        switch control.usage {
        case 0xEA: return "Volume Up"
        case 0xE9: return "Volume Down"
        default: return "Center Button"
        }
    }

    private var icon: String {
        switch control.usage {
        case 0xEA: return "plus"
        case 0xE9: return "minus"
        default: return "circle.fill"
        }
    }
}

private enum MappingChoice: Hashable {
    case notSet
    case example(StarterMapping)
    case custom
    case editCustom
}

private struct CustomShortcutSheet: View {
    @ObservedObject var controller: AppController
    let control: HIDControl
    @Environment(\.dismiss) private var dismiss

    private var rule: MappingRule? { controller.mapping(for: control) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Custom shortcut").font(.title2.bold())
            Text("Record the keyboard shortcut to send when you press \(control.displayName.lowercased()).")
                .foregroundStyle(.secondary)
            ShortcutRecorder(shortcut: shortcutBinding)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 390)
    }

    private var shortcutBinding: Binding<KeyboardShortcut> {
        Binding(
            get: { rule?.shortcut ?? KeyboardShortcut(keyCode: nil, modifiers: [], keyName: nil) },
            set: { controller.setRemoteMapping(control: control, shortcut: $0, mode: rule?.mode ?? .oneShot) }
        )
    }
}


private struct EarPodsIllustration: View {
    let isConnected: Bool
    let isReady: Bool

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Capsule()
                    .fill(.white)
                    .frame(width: 6, height: 62)
                RoundedRectangle(cornerRadius: 16)
                    .fill(.white)
                    .frame(width: 50, height: 196)
                    .overlay {
                        VStack(spacing: 0) {
                            Text("+")
                                .frame(maxHeight: .infinity)
                            Divider().opacity(0.35)
                            Circle()
                                .fill(.gray.opacity(0.65))
                                .frame(width: 9, height: 9)
                                .frame(maxHeight: .infinity)
                            Divider().opacity(0.35)
                            Text("−")
                                .frame(maxHeight: .infinity)
                        }
                        .font(.system(size: 23, weight: .light))
                        .foregroundStyle(.gray.opacity(0.8))
                        .padding(.horizontal, 9)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(.gray.opacity(0.22), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.16), radius: 7, y: 4)
                Capsule()
                    .fill(.white)
                    .frame(width: 6, height: 72)
            }
            VStack {
                Spacer()
                Label(
                    isConnected ? "Connected" : (isReady ? "Remote ready" : "Not connected"),
                    systemImage: isConnected ? "checkmark.circle.fill" : (isReady ? "cable.connector" : "cable.connector.slash")
                )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isConnected ? .green : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 14)
            }
        }
    }
}
