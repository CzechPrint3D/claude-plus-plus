import AppKit
import SwiftUI

/// Progress of "Update Claude" for the progress window.
@MainActor
final class UpdateProgress: ObservableObject {
    enum Phase: Equatable {
        case quitting, installing, waitingForDownload, launching
        case done(installed: Bool)
        case deferred          // the installer is still working; profiles start after it
        case cancelled
    }

    enum ItemState: Equatable {
        case running, quitting, stuck, quit, launching, launched, failed, notRelaunched
    }

    struct Item: Identifiable, Equatable {
        let id: String           // data folder (normalized)
        let name: String
        let colorHex: String
        var state: ItemState
        var pid: pid_t?
    }

    @Published var phase: Phase = .quitting
    @Published var items: [Item] = []
    @Published var fromVersion: String
    @Published var toVersion: String
    @Published var installedVersion: String?
    @Published var detail = ""
    var startedAt = Date()
    @Published var phaseStartedAt = Date()
    /// For the window after it is closed: the menu can show it again while the update is running.
    static weak var current: UpdateProgress?

    /// The user clicked "Cancel Update" (applies only while quitting).
    var cancelRequested = false
    /// The user confirmed force quitting these profiles (ids).
    var forceRequested: Set<String> = []
    /// The profile whose force quit is being confirmed right now (the confirmation is right in the window).
    @Published var confirmingForce: String?
    /// What's new in Claude Desktop since the previous update (shown after a successful update).
    @Published var changelog: ChangelogModel?

    init(from: String, to: String) {
        fromVersion = from
        toVersion = to
    }

    func add(id: String, name: String, colorHex: String, pid: pid_t?) {
        items.append(Item(id: id, name: name, colorHex: colorHex, state: .running, pid: pid))
    }

    func set(_ phase: Phase, _ detail: String) {
        if self.phase != phase { phaseStartedAt = Date() }
        self.phase = phase
        self.detail = detail
    }

    func setState(_ id: String, _ state: ItemState, pid: pid_t? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].state = state
        if let pid { items[i].pid = pid }
    }

    var isFinished: Bool {
        switch phase { case .done, .deferred, .cancelled: return true; default: return false }
    }
}

/// The update progress window (floating, non-modal; stays above Claude's windows).
@MainActor
enum UpdateProgressWindow {
    private static var panel: NSPanel?

    static func show(_ progress: UpdateProgress) {
        if let panel, UpdateProgress.current === progress {       // the menu item while the window is open: only to front
            panel.orderFrontRegardless()
            return
        }
        UpdateProgress.current = progress
        let view = UpdateProgressView(progress: progress, onClose: { close() })
        // A hosting controller sizes the window by its content (and keeps resizing it). An NSHostingView with
        // .preferredContentSize as the content view gave a 0×0 window on macOS 27.3 (21. 12. 2026: the window was invisible).
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        let panel = self.panel ?? NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 300),
                                          styleMask: [.titled, .closable, .fullSizeContentView],
                                          backing: .buffered, defer: false)
        panel.title = String(localized: "Claude Update")
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]     // also on other desktops and over full-screen Claude
        panel.contentViewController = host
        panel.setContentSize(host.view.fittingSize)
        if self.panel == nil, let screen = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - panel.frame.width - 24, y: screen.maxY - 24))
        }
        self.panel = panel
        panel.orderFrontRegardless()
    }

    static func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

struct UpdateProgressView: View {
    @ObservedObject var progress: UpdateProgress
    var onClose: () -> Void = {}
    /// Previews only (--render-update-preview): time for the clock and for spinning the indicator.
    var renderTime: (clock: Date, spin: Double)?

    var body: some View {
        Group {
            if let renderTime {
                content(now: renderTime.clock, spin: renderTime.spin)
            } else {
                // nothing moves once the update has ended: the timeline stops (no redrawing 30 times a second)
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: progress.isFinished)) { context in
                    content(now: context.date, spin: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    @ViewBuilder
    private func content(now: Date, spin: Double) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.weight(.semibold))
                Spacer()
                Text(Self.clock(now.timeIntervalSince(progress.startedAt)))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text("Claude \(progress.fromVersion) → \(progress.toVersion)")
                .font(.callout)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                step("Quitting profiles", state: stepState(.quitting), spin: spin)
                step("Installing the update", state: stepState(.installing), spin: spin)
                step("Starting profiles", state: stepState(.launching), spin: spin)
            }

            if !progress.items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(progress.items) { item in itemRow(item, spin: spin) }
                }
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }

            if progress.confirmingForce != nil {
                Text("""
                     Force quitting stops Claude immediately. Anything it hasn't saved yet, such as a message you're \
                     writing, may be lost. If Claude is asking something in its window, it's better to answer there.
                     """)
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !progress.detail.isEmpty {
                Text(detailText(now: now))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if case .done(installed: true) = progress.phase, let changelog = progress.changelog {
                ChangelogSection(model: changelog, spin: spin)
            }

            HStack {
                if case .done(installed: true) = progress.phase {
                    Button("Full Changelog") { NSWorkspace.shared.open(ClaudeChangelog.page) }
                }
                Spacer()
                if progress.phase == .quitting {
                    Button("Cancel Update") { progress.cancelRequested = true }
                }
                if progress.isFinished {
                    Button("Close") { onClose() }.keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var title: String {
        switch progress.phase {
        case .quitting: return String(localized: "Quitting Profiles…")
        case .installing: return String(localized: "Installing Update…")
        case .waitingForDownload: return String(localized: "Waiting for New Download…")
        case .launching: return String(localized: "Starting Profiles…")
        case .done(installed: true): return String(localized: "Claude Updated")
        case .done(installed: false): return String(localized: "Update Not Installed")
        case .deferred: return String(localized: "Installer Still Working")
        case .cancelled: return String(localized: "Update Canceled")
        }
    }

    private enum StepState { case pending, active, done, failed }

    private func stepState(_ phase: UpdateProgress.Phase) -> StepState {
        let order: [UpdateProgress.Phase] = [.quitting, .installing, .launching]
        let current: Int
        switch progress.phase {
        case .quitting: current = 0
        case .installing, .waitingForDownload: current = 1
        case .launching: current = 2
        case .done(let ok): current = ok ? 3 : 3
        case .deferred: current = 1
        case .cancelled: current = 0
        }
        let mine = order.firstIndex(of: phase) ?? 0
        if case .done(installed: false) = progress.phase, mine == 1 { return .failed }
        if progress.phase == .cancelled { return mine == 0 ? .failed : .pending }
        if progress.phase == .deferred { return mine == 0 ? .done : (mine == 1 ? .active : .pending) }
        if mine < current { return .done }
        if mine == current { return .active }
        return .pending
    }

    private func step(_ text: LocalizedStringKey, state: StepState, spin: Double) -> some View {
        HStack(spacing: 8) {
            Group {
                switch state {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .active: Spinner(time: spin, size: 15)
                case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 18, height: 18)
            Text(text).fontWeight(state == .active ? .semibold : .regular)
                .foregroundStyle(state == .pending ? .secondary : .primary)
        }
    }

    private func itemRow(_ item: UpdateProgress.Item, spin: Double) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: IconCache.profile(item.colorHex, name: item.name, points: 16))
            Text(item.name)
            Spacer()
            if [.quitting, .launching].contains(item.state) { Spinner(time: spin, size: 11) }
            Text(stateText(item.state))
                .font(.callout)
                .foregroundStyle(item.state == .stuck || item.state == .failed ? .orange : .secondary)
            if item.state == .stuck {
                if progress.confirmingForce == item.id {
                    Button("Cancel") { progress.confirmingForce = nil }.controlSize(.small)
                    Button("Force Quit") {
                        progress.forceRequested.insert(item.id)
                        progress.confirmingForce = nil
                    }
                    .controlSize(.small)
                    .tint(.red)
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Force Quit") { progress.confirmingForce = item.id }
                        .controlSize(.small)
                }
            }
        }
    }

    private func stateText(_ s: UpdateProgress.ItemState) -> String {
        switch s {
        case .running: return String(localized: "running")
        case .quitting: return String(localized: "quitting…")
        case .stuck: return String(localized: "not quitting")
        case .quit: return String(localized: "quit")
        case .launching: return String(localized: "starting…")
        case .launched: return String(localized: "running")
        case .failed: return String(localized: "did not start")
        case .notRelaunched: return String(localized: "starts later")
        }
    }

    private func detailText(now: Date) -> String {
        progress.detail.replacingOccurrences(of: "{t}", with: Self.clock(now.timeIntervalSince(progress.phaseStartedAt)))
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// A macOS-style activity indicator, spun by time (same on screen and in previews).
struct Spinner: View {
    let time: Double
    var size: CGFloat = 15

    var body: some View {
        let lead = Int((time * 12).rounded(.down)) % 12      // one revolution per second
        ZStack {
            ForEach(0..<12, id: \.self) { i in
                let age = (lead - i + 12) % 12
                Capsule()
                    .fill(Color.secondary.opacity(1 - Double(age) / 13))
                    .frame(width: size * 0.12, height: size * 0.3)
                    .offset(y: -size * 0.33)
                    .rotationEffect(.degrees(Double(i) * 30))
            }
        }
        .frame(width: size, height: size)
    }
}
