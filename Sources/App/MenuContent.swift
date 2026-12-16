import AppKit
import SwiftUI

/// Obsah nabídky v liště.
struct MenuContent: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Section("Profily") {
            ForEach(Array(store.profiles.enumerated()), id: \.element.id) { index, p in
                Button {
                    store.open(p)
                } label: {
                    Label {
                        Text(title(for: p))
                    } icon: {
                        Image(nsImage: IconCache.profile(store.effectiveColorHex(p), points: 16))
                    }
                }
                .modifier(NumberShortcut(index: index))
            }
        }

        if !store.otherInstances.isEmpty {
            Section("Další běžící instance") {
                ForEach(store.otherInstances, id: \.pid) { inst in
                    Button(Paths.tilde(inst.dataPath)) { store.activate(inst) }
                }
            }
        }

        if let pending = store.pendingLogin {
            Divider()
            Button("Dokončit přihlášení „\(pending.profileName)“ – znovu spustit ostatní (\(pending.relaunch.count))") {
                LoginFlow.finish()
            }
        }

        if store.isUpdating {
            Divider()
            Text("Aktualizuji Clauda…")
        } else if let update = store.pendingUpdate {
            Divider()
            Button("Aktualizovat Clauda na \(update.version) – restartovat profily…") { UpdateFlow.start() }
        }

        Divider()
        Menu("Přihlásit profil") {
            ForEach(store.profiles) { p in
                Button(p.name) { LoginFlow.start(p) }
            }
        }
        Button("Správa profilů…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Toggle("Spouštět po přihlášení do macOS", isOn: Binding(
            get: { store.launchAtLogin },
            set: { store.setLaunchAtLogin($0) }))

        if let error = store.lastError {
            Divider()
            Button("⚠︎ " + error.prefix(110) + (error.count > 110 ? "…" : "") + "  (skrýt)") { store.lastError = nil }
        }

        Divider()
        Button("Ukončit Claude++") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func title(for p: Profile) -> String {
        var parts = [p.name]
        if store.isFront(p) { parts.append("  ·  v popředí") } else if store.isRunning(p) { parts.append("  ·  běží") }
        return parts.joined()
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
