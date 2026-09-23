import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

private enum SettingsTab: Hashable {
    case controls
    case advanced
}

struct SettingsView: View {
    @ObservedObject var controller: AppController
    @State private var selectedTab: SettingsTab = .controls
    @State private var showingPrivacyInfo = false

    var body: some View {
        VStack(spacing: 0) {
            if controller.permissionReady {
                ZStack {
                    Picker("Settings section", selection: $selectedTab) {
                        Text("Controls").tag(SettingsTab.controls)
                        Text("Advanced").tag(SettingsTab.advanced)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 250)

                    HStack {
                        Spacer()
                        Button {
                            showingPrivacyInfo.toggle()
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 16))
                        }
                        .buttonStyle(.plain)
                        .help("Privacy information")
                        .accessibilityLabel("Privacy information")
                        .popover(isPresented: $showingPrivacyInfo, arrowEdge: .top) {
                            PrivacyInfoView()
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 12)

                Divider()

                Group {
                    switch selectedTab {
                    case .controls:
                        EarPodsMappingsView(controller: controller)
                    case .advanced:
                        AdvancedMappingsView(controller: controller)
                    }
                }
            } else {
                OnboardingView(controller: controller)
            }
        }
        .frame(width: 560, height: 405)
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            controller.refreshPermissions()
            controller.restartCapture()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.pollPermissions()
        }
    }
}

private struct PrivacyInfoView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Private by design", systemImage: "lock.shield.fill")
                .font(.headline)
                .foregroundStyle(.tint)
            privacyRow("On-device", "No account, analytics, advertising, or remote service.")
            privacyRow("Headset controls only", "EarKey does not inspect normal keyboard input.")
            privacyRow("Local settings", "Shortcuts stay in EarKey's app container.")
            privacyRow("Accessibility", "Used only to send the shortcuts you choose.")
            privacyRow("Input Monitoring", "Used only to intercept configured media buttons before macOS opens Music.")
        }
        .padding(18)
        .frame(width: 330, alignment: .leading)
    }

    private func privacyRow(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct OnboardingView: View {
    @ObservedObject var controller: AppController
    private let permissionTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle().fill(.green.gradient).frame(width: 92, height: 92)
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
                Label("Input Monitoring lets EarKey intercept configured media buttons before macOS handles them.", systemImage: "headphones")
            }
            .font(.callout)
            VStack(spacing: 10) {
                Text("Allow both permissions in System Settings.\nEarKey will continue automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Allow Accessibility Access") { controller.requestPermissions() }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .controlSize(.large)
                if !controller.canListenForMediaKeys {
                    Button("Open Input Monitoring Settings") { controller.openInputMonitoringSettings() }
                }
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

private struct AdvancedMappingsView: View {
    @ObservedObject var controller: AppController
    @State private var selectedProfileID: UUID?
    @State private var addApplicationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Use shortcuts for the frontmost application", isOn: enabledBinding)
                .font(.headline)
            Text("Application shortcuts override Controls while that app is active. Buttons left on Use Default keep their normal action.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Divider()

            HStack(alignment: .top, spacing: 16) {
                applicationList
                Divider()
                profileEditor
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .onAppear { selectFirstProfileIfNeeded() }
        .onReceive(controller.$applicationProfiles) { _ in selectFirstProfileIfNeeded() }
        .alert("Could not add application", isPresented: addApplicationErrorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(addApplicationError ?? "The selected item is not a macOS application.")
        }
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { controller.applicationMappingsEnabled },
            set: { controller.setApplicationMappingsEnabled($0) }
        )
    }

    private var applicationList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Applications")
                .font(.subheadline.weight(.semibold))

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(controller.applicationProfiles) { profile in
                        Button {
                            selectedProfileID = profile.id
                        } label: {
                            HStack(spacing: 8) {
                                ApplicationIcon(bundleIdentifier: profile.bundleIdentifier)
                                    .frame(width: 22, height: 22)
                                Text(profile.applicationName)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                            .background(
                                selectedProfileID == profile.id
                                    ? Color.accentColor.opacity(0.2)
                                    : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 6) {
                Button(action: addApplication) {
                    Image(systemName: "plus")
                }
                .help("Add application")
                Button(action: removeSelectedApplication) {
                    Image(systemName: "minus")
                        .frame(width: 30, height: 26)
                        .contentShape(Rectangle())
                }
                .disabled(selectedProfileID == nil)
                .help("Remove application")
                Spacer()
            }
            .buttonStyle(.borderless)
        }
        .frame(width: 155, alignment: .leading)
    }

    @ViewBuilder
    private var profileEditor: some View {
        if let profileID = selectedProfileID,
           let profile = controller.applicationProfile(id: profileID) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ApplicationIcon(bundleIdentifier: profile.bundleIdentifier)
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(profile.applicationName).font(.headline)
                        Text("When this application is frontmost")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(AppController.remoteControls, id: \.self) { control in
                    ApplicationMappingControlRow(
                        controller: controller,
                        profileID: profileID,
                        control: control
                    )
                }
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "app.badge")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                Text("Add an application")
                    .font(.headline)
                Text("Choose Chrome, Teams, or another app, then assign its remote shortcuts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Add Application…", action: addApplication)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var addApplicationErrorBinding: Binding<Bool> {
        Binding(
            get: { addApplicationError != nil },
            set: { if !$0 { addApplicationError = nil } }
        )
    }

    private func selectFirstProfileIfNeeded() {
        if let selectedProfileID,
           controller.applicationProfiles.contains(where: { $0.id == selectedProfileID }) {
            return
        }
        selectedProfileID = controller.applicationProfiles.first?.id
    }

    private func addApplication() {
        let panel = NSOpenPanel()
        panel.title = "Choose an application"
        panel.prompt = "Add"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.resolvesAliases = true

        // A modal panel remains reliable when EarKey transitions between its
        // menu-bar and regular activation policies. Sheet presentation can be
        // silently ignored while that transition is still settling.
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let applicationURL = panel.url else { return }
        guard let profileID = controller.addApplicationProfile(for: applicationURL) else {
            addApplicationError = "EarKey could not read the selected application's identifier."
            return
        }
        selectedProfileID = profileID
    }

    private func removeSelectedApplication() {
        guard let selectedProfileID else { return }
        controller.removeApplicationProfile(selectedProfileID)
        self.selectedProfileID = controller.applicationProfiles.first?.id
    }
}

private struct ApplicationIcon: View {
    let bundleIdentifier: String

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "app")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(contentMode: .fit)
    }

    private var icon: NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return nil
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

private struct ApplicationMappingControlRow: View {
    @ObservedObject var controller: AppController
    let profileID: UUID
    let control: HIDControl
    @State private var showingCustomShortcut = false

    private var rule: MappingRule? {
        controller.applicationMapping(profileID: profileID, control: control)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 7) {
                Picker("Action", selection: actionBinding) {
                    Text("Use Default").tag(ApplicationMappingChoice.useDefault)
                    ForEach(StarterMapping.allCases) { starter in
                        Text("\(starter.title) — \(starter.detail)")
                            .tag(ApplicationMappingChoice.example(starter))
                    }
                    Divider()
                    if rule != nil {
                        Text(customActionTitle).tag(ApplicationMappingChoice.custom)
                    }
                    Text(rule == nil ? "Custom…" : "Edit custom…")
                        .tag(ApplicationMappingChoice.editCustom)
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)

                if case .custom = selectedAction {
                    Picker("Activation", selection: modeBinding) {
                        Text("Tap").tag(MappingMode.oneShot)
                        Text("While Held").tag(MappingMode.holdThrough)
                    }
                    .labelsHidden()
                    .frame(width: 102)
                }
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 9))
        .sheet(isPresented: $showingCustomShortcut) {
            ApplicationCustomShortcutSheet(
                controller: controller,
                profileID: profileID,
                control: control
            )
        }
    }

    private var actionBinding: Binding<ApplicationMappingChoice> {
        Binding(
            get: { selectedAction },
            set: { choice in
                switch choice {
                case .useDefault:
                    controller.setApplicationMapping(
                        profileID: profileID,
                        control: control,
                        shortcut: KeyboardShortcut(keyCode: nil, modifiers: [], keyName: nil),
                        mode: .oneShot
                    )
                case .example(let starter):
                    controller.applyStarterMapping(starter, to: control, profileID: profileID)
                case .custom:
                    break
                case .editCustom:
                    showingCustomShortcut = true
                }
            }
        )
    }

    private var selectedAction: ApplicationMappingChoice {
        guard rule != nil else { return .useDefault }
        if let starter = controller.starterMapping(profileID: profileID, control: control) {
            return .example(starter)
        }
        return .custom
    }

    private var customActionTitle: String {
        "Custom — \(rule?.shortcut.displayName ?? "Not set")"
    }

    private var modeBinding: Binding<MappingMode> {
        Binding(
            get: { rule?.mode ?? .oneShot },
            set: { mode in
                guard let shortcut = rule?.shortcut else { return }
                controller.setApplicationMapping(
                    profileID: profileID,
                    control: control,
                    shortcut: shortcut,
                    mode: mode
                )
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

private enum ApplicationMappingChoice: Hashable {
    case useDefault
    case example(StarterMapping)
    case custom
    case editCustom
}

private struct ApplicationCustomShortcutSheet: View {
    @ObservedObject var controller: AppController
    let profileID: UUID
    let control: HIDControl
    @Environment(\.dismiss) private var dismiss

    private var rule: MappingRule? {
        controller.applicationMapping(profileID: profileID, control: control)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Custom application shortcut").font(.title2.bold())
            Text("Record the shortcut to use for \(control.displayName.lowercased()) while this application is frontmost.")
                .foregroundStyle(.secondary)
            ShortcutRecorder(shortcut: shortcutBinding)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private var shortcutBinding: Binding<KeyboardShortcut> {
        Binding(
            get: { rule?.shortcut ?? KeyboardShortcut(keyCode: nil, modifiers: [], keyName: nil) },
            set: {
                controller.setApplicationMapping(
                    profileID: profileID,
                    control: control,
                    shortcut: $0,
                    mode: rule?.mode ?? .oneShot
                )
            }
        )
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
                    .frame(width: 6, height: 55)
                RemoteCableProtector()
                RoundedRectangle(cornerRadius: 16)
                    .fill(.white)
                    .frame(width: 50, height: 196)
                    .overlay {
                        VStack(spacing: 0) {
                            Text("+")
                                .frame(maxHeight: .infinity)
                            Divider().opacity(0.35)
                            RoundedRectangle(cornerRadius: 9)
                                .fill(.gray.opacity(0.28))
                                .frame(width: 50, height: 88)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 9)
                                        .stroke(.gray.opacity(0.24), lineWidth: 1)
                                }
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
                RemoteCableProtector()
                Capsule()
                    .fill(.white)
                    .frame(width: 6, height: 65)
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

private struct RemoteCableProtector: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(.white)
            .frame(width: 14, height: 7)
            .overlay {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(.gray.opacity(0.16), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
    }
}
