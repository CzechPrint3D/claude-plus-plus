import AppKit
import SwiftUI

/// Profile icons (color and first letter) and the Claude++ icon for the window and the menu, cached.
@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func profile(_ hex: String, name: String, points: CGFloat) -> NSImage {
        let key = "\(hex.uppercased())|\(Icons.initial(of: name) ?? "")@\(points)"
        if let img = cache[key] { return img }
        let color = NSColor(hex: hex) ?? .gray
        let img: NSImage
        if let cg = Icons.profileIcon(pixels: Int(points * 2), color: color, name: name) {
            img = NSImage(cgImage: cg, size: NSSize(width: points, height: points))
        } else {
            img = Icons.dot(color, filled: true, size: points)
        }
        cache[key] = img
        return img
    }

    static func app(points: CGFloat) -> NSImage {
        let key = "app@\(points)"
        if let img = cache[key] { return img }
        let img = Icons.appIcon(pixels: Int(points * 2)).map { NSImage(cgImage: $0, size: NSSize(width: points, height: points)) }
            ?? NSImage()
        cache[key] = img
        return img
    }
}

/// The “Manage Profiles” window (app Settings, ⌘,).
struct ManageView: View {
    @EnvironmentObject private var store: ProfileStore
    @State private var showAdd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 16)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.profiles) { p in
                        ProfileCard(profile: p)
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 4)
            }
            .frame(minHeight: 260, idealHeight: 430, maxHeight: 560)

            if let error = store.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24).padding(.top, 10)
            }

            Divider().padding(.top, 14)
            footer
                .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showAdd) {
            AddProfileSheet(isPresented: $showAdd).environmentObject(store)
        }
        .onAppear {
            NSApp.activate()
            store.showsAccounts = true
            store.refresh()
        }
        .onDisappear { store.showsAccounts = false }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(nsImage: IconCache.app(points: 56))
            VStack(alignment: .leading, spacing: 3) {
                Text("Claude Profiles").font(.title2.weight(.semibold))
                Text(String(localized: "Each profile is the original Claude with its own data and its own sign-in.")
                     + store.accountRules.map { rule -> String in
                         let domains = rule.domains.joined(separator: ", @")
                         return " " + String(localized: "Accounts @\(domains) always use the “\(rule.label)” color.")
                     }.joined())
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                showAdd = true
            } label: {
                Label("Add Profile", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Toggle("Open Claude++ at Login", isOn: Binding(
                get: { store.launchAtLogin },
                set: { store.setLaunchAtLogin($0) }))
            .toggleStyle(.switch)
            .controlSize(.small)
            Spacer()
            Menu {
                Button("Show Configuration (JSON) in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Paths.configFile])
                }
                Button("Reload Configuration") { store.reload() }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}

// MARK: - Profile card

private struct ProfileCard: View {
    let profile: Profile
    @EnvironmentObject private var store: ProfileStore

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ColorChooser(selected: profile.color, name: profile.name, effective: store.effectiveColorHex(profile), iconSize: 44) {
                do { try store.setColor(profile.id, $0) } catch { Alerts.error(error) }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(profile.name)
                        .font(.headline)
                        .onTapGesture(count: 2) { RenameFlow.run(profile) }
                        .help("Double-click to rename")
                    if profile.isDefault { Pill(text: String(localized: "default"), color: .secondary) }
                    StatusPill(running: store.isRunning(profile), front: store.isFront(profile))
                }
                Label(accountText, systemImage: "person.crop.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label(Paths.tilde(profile.dataPath), systemImage: "folder")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                if !profile.isDefault {
                    Toggle(isOn: Binding(get: { profile.codeConfigFolder != nil },
                                         set: { on in
                                             do { try store.setSeparateCode(profile.id, on) } catch { Alerts.error(error) }
                                         })) {
                        Text("Own Claude Code settings (~/\(ProfileStore.codeFolder(forDataFolder: profile.dataFolder ?? "Claude-")))")
                            .font(.caption)
                    }
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Passes CLAUDE_CONFIG_DIR to the profile. Takes effect the next time the profile opens.")
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Button(store.isRunning(profile) ? "Switch" : "Open") { store.open(profile) }
                    .controlSize(.regular)
                Menu {
                    Button("Sign In…") { LoginFlow.start(profile) }
                    Button("Rename…") { RenameFlow.run(profile) }
                    Button("Show Data in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: profile.dataPath)])
                    }
                    if !profile.isDefault {
                        Divider()
                        Button("Remove Profile…", role: .destructive) { RemoveFlow.run(profile) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More Actions")
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(store.isFront(profile)
                              ? Color(nsColor: store.effectiveColor(profile)).opacity(0.7)
                              : Color(nsColor: .separatorColor),
                              lineWidth: store.isFront(profile) ? 1.5 : 1)
        )
    }

    private var accountText: String {
        guard let domain = store.accountDomains[profile.id] else {
            return String(localized: "Account: unknown (not signed in or not detected yet)")
        }
        if let rule = store.accountRule(for: profile) { return String(localized: "Account @\(domain) · color \(rule.label)") }
        return String(localized: "Account @\(domain)")
    }
}

private struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

private struct StatusPill: View {
    let running: Bool
    let front: Bool
    var body: some View {
        if front {
            Pill(text: String(localized: "● in front"), color: .green)
        } else if running {
            Pill(text: String(localized: "● running"), color: .green)
        } else {
            Pill(text: String(localized: "not running"), color: .secondary)
        }
    }
}

/// Color picker: the profile icon, which shows the palette when clicked. When an account rule (accountColors)
/// sets the color, the icon shows that color and the chosen profile color applies only to other accounts.
private struct ColorChooser: View {
    let selected: String
    var name: String = ""
    var effective: String? = nil
    var iconSize: CGFloat = 32
    let onPick: (String) -> Void
    private var locked: Bool { effective != nil && effective!.uppercased() != selected.uppercased() }

    var body: some View {
        Menu {
            Section(locked ? "Color for other accounts – the signed-in account’s color is set by a domain rule" : "Profile Color") {
                ForEach(Palette.colors, id: \.hex) { c in
                    Button {
                        onPick(c.hex)
                    } label: {
                        Label {
                            Text(c.name)
                        } icon: {
                            Image(nsImage: Icons.dot(NSColor(hex: c.hex) ?? .gray, filled: c.hex.uppercased() == selected.uppercased()))
                        }
                    }
                }
            }
        } label: {
            Image(nsImage: IconCache.profile(effective ?? selected, name: name, points: iconSize))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(locked ? "The signed-in account’s color is set by a domain rule; the chosen color applies to other accounts" : "Change the profile color")
    }
}

// MARK: - New profile

private struct AddProfileSheet: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var store: ProfileStore
    @State private var name = ""
    @State private var color = ""
    @State private var separateCode = true
    @State private var loginAfter = true

    var body: some View {
        let chosen = color.isEmpty ? Palette.firstUnused(in: store.profiles) : color
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let result: Result<ProfileStore.NewProfilePlan, Error>? = trimmed.isEmpty ? nil : Result { try store.plan(name: name) }
        let plan = try? result?.get()

        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ColorChooser(selected: chosen, name: name, iconSize: 52) { color = $0 }
                VStack(alignment: .leading, spacing: 4) {
                    Text("New Profile").font(.title3.weight(.semibold))
                    Text("Click the icon to choose a color. You’ll see it in the menu bar and the Claude++ menu; in the Dock, every profile has the regular Claude icon.").font(.caption).foregroundStyle(.secondary)
                }
            }

            TextField("Profile name, e.g. Personal", text: $name)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Own Claude Code settings (CLAUDE_CONFIG_DIR)", isOn: $separateCode)
                Toggle("Open and sign in after adding", isOn: $loginAfter)
            }
            .toggleStyle(.checkbox)

            Group {
                if let plan {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("~/Library/Application Support/\(plan.dataFolder)"
                              + (plan.dataFolderExists ? " – " + String(localized: "the folder exists; its data will be used") : ""),
                              systemImage: "folder")
                        if separateCode { Label("~/\(plan.codeConfigFolder)", systemImage: "terminal") }
                    }
                    .foregroundStyle(.secondary)
                } else if case .failure(let error)? = result {
                    Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                } else {
                    Text("The data folder and the Claude Code settings folder are named after the profile.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .frame(minHeight: 48, alignment: .topLeading)

            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("Add Profile") { add(color: chosen) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(plan == nil)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private func add(color hex: String) {
        do {
            let p = try store.addProfile(name: name, color: hex, separateCode: separateCode)
            isPresented = false
            if loginAfter {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { LoginFlow.start(p) }
            }
        } catch {
            Alerts.error(error)
        }
    }
}

// MARK: - Preview for checking the look

@MainActor
enum UIPreview {
    /// Renders the Manage Profiles window to PNG (light and dark appearance) without showing it on screen.
    static func render(to dir: URL) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let views: [(String, AnyView)] = [
                ("manage", AnyView(ManageView().environmentObject(ProfileStore.shared))),
                ("new", AnyView(AddProfileSheet(isPresented: .constant(true)).environmentObject(ProfileStore.shared))),
            ]
            for (name, view) in views {
                let host = NSHostingView(rootView: view)
                let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 680, height: 700),
                                      styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                window.setContentSize(host.fittingSize)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: dir.appendingPathComponent("window-\(name)-\(suffix).png"))
                }
            }
        }
    }
}
