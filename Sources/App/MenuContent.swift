import AppKit
import SwiftUI

/// The menu bar menu.
struct MenuContent: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Section("Profiles") {
            ForEach(Array(store.profiles.enumerated()), id: \.element.id) { index, p in
                Button {
                    store.open(p)
                } label: {
                    Label {
                        Text(title(for: p))
                    } icon: {
                        Image(nsImage: IconCache.profile(store.effectiveColorHex(p), name: p.name, points: 16))
                    }
                }
                .modifier(NumberShortcut(index: index))
            }
        }

        if !store.otherInstances.isEmpty {
            Section("Other Running Instances") {
                ForEach(store.otherInstances, id: \.pid) { inst in
                    Button(Paths.tilde(inst.dataPath)) { store.activate(inst) }
                }
            }
        }

        if let pending = store.pendingLogin {
            Divider()
            Button("Finish Sign-In to “\(pending.profileName)” – Restart Others (\(String(pending.relaunch.count)))") {
                LoginFlow.finish()
            }
        }

        if store.isUpdating {
            Divider()
            Button("Updating Claude – Show Progress…") {
                if let progress = UpdateProgress.current { UpdateProgressWindow.show(progress) }
            }
        } else if let update = store.pendingUpdate {
            Divider()
            Button("Update Claude to \(update.version) – Restart Profiles…") { UpdateFlow.start() }
        }

        Divider()
        Menu("Sign In to a Profile") {
            ForEach(store.profiles) { p in
                Button(p.name) { LoginFlow.start(p) }
            }
        }
        Button("Manage Profiles…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Toggle("Open at Login", isOn: Binding(
            get: { store.launchAtLogin },
            set: { store.setLaunchAtLogin($0) }))

        if let release = store.selfUpdate {
            Divider()
            Button("Claude++ \(release.version) Available…") { SelfUpdate.offer(release) }
        }
        Menu("Claude++ Updates") {
            Button("Check for Updates") { SelfUpdate.checkIfDue(force: true) }
            Toggle("Offer New Versions from GitHub", isOn: Binding(
                get: { SelfUpdate.enabled },
                set: { SelfUpdate.enabled = $0; store.objectWillChange.send() }))
        }
        Menu("Language") {
            ForEach(AppLanguage.allCases, id: \.self) { language in
                Toggle(language.menuTitle, isOn: Binding(
                    get: { AppSettings.language == language },
                    set: { if $0, AppSettings.language != language { AppSettings.setLanguage(language, restart: true) } }))
            }
        }
        Menu("Appearance") {
            ForEach(AppAppearance.allCases, id: \.self) { appearance in
                Toggle(appearance.menuTitle, isOn: Binding(
                    get: { AppSettings.appearance == appearance },
                    set: { if $0 { AppSettings.setAppearance(appearance); store.objectWillChange.send() } }))
            }
        }

        if let error = store.lastError {
            Divider()
            Button("⚠︎ " + error.prefix(110) + (error.count > 110 ? "…" : "") + "  " + String(localized: "(hide)")) { store.lastError = nil }
        }

        Divider()
        // installed version, for information (a disabled item)
        Text(verbatim: "Claude++ \(SelfUpdate.currentVersion)")
        Button("Quit Claude++") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func title(for p: Profile) -> String {
        if store.isFront(p) { return String(localized: "\(p.name)  ·  in front") }
        if store.isRunning(p) { return String(localized: "\(p.name)  ·  running") }
        return p.name
    }
}

private struct NumberShortcut: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if index < 9 {
            content.keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
        } else {
            content
        }
    }
}
