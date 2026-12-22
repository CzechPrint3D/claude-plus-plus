import AppKit
import Combine
import SwiftUI

/// Everything the menu shows, in one value (so that the menu can also be tested and drawn with made-up states).
@MainActor
struct MenuState {
    enum Status: Equatable { case front, running, off, starting, restarting, working, waiting(Int) }

    struct Row {
        let id: String
        let name: String
        let hex: String
        let status: Status
        var limits: UsageLimits?
        let open: @MainActor () -> Void
    }

    var rows: [Row] = []
    var events: [MenuEvent] = []
    var others: [(title: String, open: @MainActor () -> Void)] = []
    var display: LimitDisplay = .weekly
    var frontName: String?
    var frontColor: NSColor?

    /// The menu is built again only when this changes.
    var signature: String {
        rows.map { "\($0.id)|\($0.name)|\($0.hex)|\($0.status)|\($0.limits.map { "\($0.weekLeft),\($0.fiveHourLeft ?? -1),\($0.isStale())" } ?? "-")" }
            .joined(separator: "\n") + "\n" + events.map(\.signature).joined(separator: "\n") + others.map(\.title).joined() + display.rawValue
            + (frontName ?? "-") + (frontColor?.description ?? "")
    }
}

extension MenuState {
    /// The current state of the app.
    static func current() -> MenuState {
        let store = ProfileStore.shared
        let progress = store.isUpdating ? UpdateProgress.current : nil
        var state = MenuState()
        state.display = LimitDisplay.current
        for p in store.profiles {
            let inst = store.instance(for: p)
            let chats = inst.flatMap { ChatActivity.shared.states[$0.pid] }
            let status: Status
            if let item = progress?.items.first(where: { $0.id == ClaudeControl.folded(p.dataPath) }), item.state != .launched, item.state != .failed {
                status = .restarting
            } else if inst == nil {
                status = store.isLaunching(p) ? .starting : .off
            } else if let waiting = chats?.waiting.count, waiting > 0 {
                status = .waiting(waiting)
            } else if chats?.isWorking == true {
                status = .working
            } else {
                status = store.isFront(p) ? .front : .running
            }
            state.rows.append(Row(id: p.id, name: p.name, hex: store.effectiveColorHex(p), status: status,
                                  limits: state.display == .off ? nil : UsageLimitsCache.limits(dataPath: p.dataPath),
                                  open: { store.open(p) }))
        }
        state.others = store.otherInstances.map { inst in (Paths.tilde(inst.dataPath), { store.activate(inst) }) }
        if let front = store.frontProfile {
            state.frontName = front.name
            state.frontColor = store.effectiveColor(front)
        }
        state.events = events(progress: progress, rows: state.rows)
        return state
    }

    /// Most important first: the first one is the card and the badge.
    private static func events(progress: UpdateProgress?, rows: [Row]) -> [MenuEvent] {
        let store = ProfileStore.shared
        var events: [MenuEvent] = []
        if store.isUpdating {
            events.append(updating(progress))
        }
        if let error = store.lastError {
            let short = error.count > 170 ? String(error.prefix(170)) + "…" : error
            events.append(MenuEvent(id: "error", tone: .problem, symbol: "exclamationmark", title: String(localized: "Something Went Wrong"),
                                    detail: short, primary: .init(title: String(localized: "Hide")) { store.lastError = nil }))
        }
        if let pending = store.pendingLogin {
            events.append(MenuEvent(id: "login", tone: .attention, symbol: "person.fill",
                                    title: String(localized: "Finish Sign-In to “\(pending.profileName)”"),
                                    detail: String(localized: "Then the other profiles start again (\(String(pending.relaunch.count)))"),
                                    primary: .init(title: String(localized: "Finish")) { LoginFlow.finish() }))
        }
        if !store.isUpdating, let update = store.pendingUpdate {
            events.append(claudeUpdate(update, running: store.instances.count))
        }
        if let release = store.selfUpdate {
            events.append(appUpdate(release))
        }
        for p in store.profiles {
            guard let inst = store.instance(for: p), store.frontPID != inst.pid,
                  let chats = ChatActivity.shared.states[inst.pid], let first = chats.waiting.first else { continue }
            events.append(waitingChat(profile: p.name, id: p.id) {
                ClaudeControl.open(link: NotificationClicks.link(for: first), in: inst.app)
            })
        }
        if let done = store.finishedUpdate, !store.isUpdating {
            events.append(finished(done))
        }
        for row in rows {
            guard let l = row.limits, Date().timeIntervalSince(l.at) < UsageLimits.warnFor, lowest(l) <= 10, !StatusMenuController.hiddenLimits.contains(row.id) else { continue }
            events.append(lowLimit(profile: row.name, id: row.id, limits: l, open: row.open))
        }
        return events
    }

    private static func lowest(_ l: UsageLimits) -> Int { min(l.weekLeft, l.fiveHourLeft ?? 100) }

    // Each event as a function of plain values, also for the previews and tests.

    static func updating(_ progress: UpdateProgress?) -> MenuEvent {
        let (step, text): (Int, String)
        switch progress?.phase {
        case .installing: (step, text) = (2, String(localized: "installing"))
        case .waitingForDownload: (step, text) = (2, String(localized: "waiting for the download"))
        case .launching, .done, .deferred: (step, text) = (3, String(localized: "starting profiles"))
        case .quitting, .cancelled, nil: (step, text) = (1, String(localized: "quitting profiles"))
        }
        return MenuEvent(id: "updating", tone: .claude, symbol: "arrow.triangle.2.circlepath", title: String(localized: "Updating Claude"),
                         detail: String(localized: "Step \(String(step)) of 3 · \(text)"), step: step, startedAt: progress?.startedAt,
                         primary: .init(title: String(localized: "Show Progress")) {
                             if let progress = UpdateProgress.current { UpdateProgressWindow.show(progress) }
                         })
    }

    static func claudeUpdate(_ update: PendingUpdate, running: Int) -> MenuEvent {
        MenuEvent(id: "claude-update", tone: .claude, symbol: "arrow.down", title: String(localized: "Claude \(update.version) Is Ready"),
                  detail: running == 0 ? String(localized: "Installs right away, no profile is running")
                      : String(localized: "Running profiles restart (\(String(running)))"),
                  primary: .init(title: String(localized: "Update…")) { UpdateFlow.start() },
                  secondary: .init(title: String(localized: "What’s New")) {
                      ClaudeNewsWindow.showPending(from: update.installed, to: update.version)
                  })
    }

    static func appUpdate(_ release: SelfRelease) -> MenuEvent {
        MenuEvent(id: "app-update", tone: .app, symbol: "arrow.down", title: String(localized: "Claude++ \(release.version) Is Available"),
                  detail: String(localized: "You have \(SelfUpdate.currentVersion) · profiles keep running"), showsAppIcon: true,
                  primary: .init(title: String(localized: "Update")) {
                      let model = SelfUpdateModel(state: .offer(release, current: SelfUpdate.currentVersion))
                      SelfUpdateWindow.show(model)
                      SelfUpdate.install(release, model: model)
                  },
                  secondary: .init(title: String(localized: "What’s New")) { SelfUpdate.offer(release) })
    }

    static func waitingChat(profile: String, id: String, open: @escaping @MainActor () -> Void) -> MenuEvent {
        MenuEvent(id: "chat-" + id, tone: .attention, symbol: "hand.raised.fill", title: String(localized: "\(profile) Is Waiting for You"),
                  detail: String(localized: "A chat needs your answer or permission"),
                  primary: .init(title: String(localized: "Open Chat"), run: open))
    }

    static func finished(_ done: FinishedUpdate) -> MenuEvent {
        MenuEvent(id: "finished", tone: .done, symbol: "checkmark", title: String(localized: "Claude Is Up to Date"),
                  detail: String(localized: "Updated to \(done.to)"),
                  primary: .init(title: String(localized: "What’s New")) {
                      ProfileStore.shared.finishedUpdate = nil
                      ClaudeNewsWindow.show(from: done.from, to: done.to, since: done.since)
                  },
                  secondary: .init(title: String(localized: "Hide")) { ProfileStore.shared.finishedUpdate = nil })
    }

    static func lowLimit(profile: String, id: String, limits l: UsageLimits, open: @escaping @MainActor () -> Void) -> MenuEvent {
        let five = l.fiveHourLeft ?? 100
        let weekIsLower = l.weekLeft <= five
        let title = weekIsLower ? String(localized: "\(profile): \(String(l.weekLeft))% of the Week Left")
            : String(localized: "\(profile): \(String(five))% of 5 Hours Left")
        let detail = weekIsLower ? (l.fiveHourLeft.map { String(localized: "5-hour limit: \(String($0))% left") } ?? "")
            : String(localized: "Weekly limit: \(String(l.weekLeft))% left")
        return MenuEvent(id: "limit-" + id, tone: .problem, symbol: "gauge.with.dots.needle.0percent", title: title, detail: detail,
                         primary: .init(title: String(localized: "Open \(profile)"), run: open),
                         secondary: .init(title: String(localized: "Hide")) {
                             StatusMenuController.hiddenLimits.insert(id)
                             StatusMenuController.shared.refresh()
                         })
    }
}

/// The menu bar icon and its menu: a system menu (keyboard, VoiceOver and submenus work as everywhere), with a card at the top.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    static let shared = StatusMenuController()
    /// Profiles whose low limit the user hid (until Claude++ restarts or the limit goes up).
    static var hiddenLimits: Set<String> = []

    /// Where the state comes from (replaced in tests).
    var source: @MainActor () -> MenuState = { MenuState.current() }
    let menu = NSMenu()
    private(set) var statusItem: NSStatusItem?
    private var observers: Set<AnyCancellable> = []
    private var progressObserver: AnyCancellable?
    private var refreshQueued = false
    private var shown = ""
    private var shownButton: String?
    /// The name of the profile next to the icon is left out until then, because the item didn't fit in the menu bar with it.
    private var nameLeftOutUntil = Date.distantPast
    private var nextFitCheck = Date.distantPast
    private var state = MenuState()
    private var clock: Timer?
    private var limitsTimer: Timer?
    private var isOpen = false
    private var cardView: NSHostingView<EventCard>?
    private static let width: CGFloat = 300

    func start() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // the name SwiftUI used in Claude++ up to 1.4: the icon stays where the user put it
        item.autosaveName = "Item-0"
        item.button?.imagePosition = .imageLeading
        menu.delegate = self
        menu.autoenablesItems = false
        menu.minimumWidth = Self.width
        item.menu = menu
        statusItem = item
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
            .filter { [weak self] in ($0.object as? NSWindow) === self?.statusItem?.button?.window }
            .debounce(for: .seconds(0.7), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.leaveOutNameIfHidden() }.store(in: &observers)
        ProfileStore.shared.objectWillChange.sink { [weak self] _ in self?.queueRefresh() }.store(in: &observers)
        ChatActivity.shared.objectWillChange.sink { [weak self] _ in self?.queueRefresh() }.store(in: &observers)
        let t = Timer(timeInterval: 60, repeats: true) { _ in Task { @MainActor in StatusMenuController.shared.refresh() } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        limitsTimer = t
        refresh()
        // everything the first click would have to load is loaded once Claude++ has started
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { self.prepare() } }
    }

    /// Builds the menu and draws a card and the pictures once, off screen.
    private func prepare() {
        guard !isOpen else { return }
        build()
        let card = EventCard(event: MenuEvent(id: "", tone: .claude, symbol: "arrow.down", title: " ", detail: " ", step: 1,
                                              primary: .init(title: " ") {}, secondary: .init(title: " ") {}))
        let host = NSHostingView(rootView: card)
        host.frame = NSRect(x: 0, y: 0, width: Self.width, height: 130)
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep) }
    }

    /// `objectWillChange` comes before the change; several changes at once are drawn once.
    private func queueRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { MainActor.assumeIsolated {
            self.refreshQueued = false
            self.refresh()
        } }
    }

    func refresh() {
        progressObserver = ProfileStore.shared.isUpdating
            ? UpdateProgress.current?.objectWillChange.sink { [weak self] _ in self?.queueRefresh() } : nil
        state = source()
        for row in state.rows where Self.hiddenLimits.contains(row.id) {
            if let l = row.limits, min(l.weekLeft, l.fiveHourLeft ?? 100) > 10 { Self.hiddenLimits.remove(row.id) }
        }
        updateButton()
        // an open menu changes only when something it shows changed; a closed one is built when it opens
        if isOpen, state.signature != shown { build() }
    }

    private func updateButton() {
        guard let button = statusItem?.button else { return }
        // the state is checked often, the icon is drawn only when it looks different
        let name = Date() < nameLeftOutUntil ? nil : state.frontName
        let look = "\(name ?? "")|\(state.frontColor?.description ?? "")|\(state.events.first.map { "\($0.tone)|\($0.symbol)|\($0.signature)" } ?? "")"
        guard look != shownButton else { return }
        shownButton = look
        button.image = Icons.menuBar(color: state.frontColor)
        let title = NSMutableAttributedString()
        if let name {
            title.append(NSAttributedString(string: name, attributes: [.font: NSFont.menuBarFont(ofSize: 0)]))
        }
        if let event = state.events.first {
            if title.length > 0 { title.append(NSAttributedString(string: "  ")) }
            let attachment = NSTextAttachment()
            attachment.image = MenuArt.badge(symbol: event.symbol, color: event.tone.color, step: event.step)
            attachment.bounds = NSRect(x: 0, y: -3, width: 16, height: 16)
            title.append(NSAttributedString(attachment: attachment))
        }
        button.attributedTitle = title
        let label = ["Claude++", state.frontName, state.events.first?.title].compactMap { $0 }.joined(separator: ", ")
        button.setAccessibilityLabel(label)
        button.toolTip = state.events.first?.title
        if name != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { MainActor.assumeIsolated { self.leaveOutNameIfHidden() } } }
    }

    /// With a full menu bar macOS hides the items that don't fit (macOS 27 behind «), and the wider one with a name first. The
    /// icon and its badge matter more than the name, so then the name is left out for a while.
    private func leaveOutNameIfHidden() {
        guard state.frontName != nil, Date() >= nameLeftOutUntil, Date() >= nextFitCheck, isHidden else { return }
        nameLeftOutUntil = Date().addingTimeInterval(3600)
        log.notice("The menu bar item doesn't fit; leaving out the name of the profile")
        updateButton()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated {
            // still hidden without the name: something else covers the whole menu bar (a full-screen app, the lock screen)
            guard self.isHidden else { return }
            log.notice("The menu bar item is hidden without the name too")
            self.nameLeftOutUntil = .distantPast
            self.nextFitCheck = Date().addingTimeInterval(60)
            self.updateButton()
        } }
    }

    private var isHidden: Bool {
        guard let window = statusItem?.button?.window else { return false }
        return !window.occlusionState.contains(.visible)
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        state = source()
        build()
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isOpen = true
        let t = Timer(timeInterval: 1, repeats: true) { _ in Task { @MainActor in StatusMenuController.shared.tick() } }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isOpen = false
        clock?.invalidate()
        clock = nil
    }

    /// The clock of a running update.
    private func tick() {
        guard let first = state.events.first, first.startedAt != nil, let cardView else { return }
        cardView.rootView = card(first)
    }

    private func card(_ event: MenuEvent) -> EventCard {
        EventCard(event: event, now: Date(), willRun: { [weak self] action in
            // the menu closes first: actions show windows and dialogs
            self?.menu.cancelTracking()
            DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
        })
    }

    private func build() {
        shown = state.signature
        menu.removeAllItems()
        cardView = nil
        if let first = state.events.first {
            let host = NSHostingView(rootView: card(first))
            host.frame.size.width = Self.width
            host.frame.size.height = NSHostingController(rootView: card(first)).sizeThatFits(in: NSSize(width: Self.width, height: 1000)).height
            host.autoresizingMask = [.width]
            cardView = host
            // the title and the action are for VoiceOver and typing; the view draws the item
            let item = MenuAction(first.title, first.primary.run)
            item.view = host
            menu.addItem(item)
            for event in state.events.dropFirst() {
                let row = MenuAction(event.title, event.primary.run)
                set(row, image: event.showsAppIcon ? IconCache.app(points: 22)
                    : MenuArt.badge(symbol: event.symbol, color: event.tone.color, step: event.step, points: 22), detail: event.detail)
                menu.addItem(row)
            }
            menu.addItem(.separator())
        }
        for (i, p) in state.rows.enumerated() {
            let item = MenuAction(p.name, p.open)
            if i < 9 { item.keyEquivalent = String(i + 1) }
            set(item, image: MenuArt.profile(hex: p.hex, name: p.name, running: p.status != .off, display: state.display, limits: p.limits),
                detail: Self.detail(p, display: state.display))
            menu.addItem(item)
        }
        if !state.others.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: String(localized: "Other Running Instances")))
            for other in state.others { menu.addItem(MenuAction(other.title, other.open)) }
        }
        menu.addItem(.separator())
        addCommands()
    }

    /// Two lines and an image that macOS 27 would hide by default.
    private func set(_ item: NSMenuItem, image: NSImage, detail: String) {
        item.image = image
        if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
        guard !detail.isEmpty else { return }
        if #available(macOS 14.4, *) {
            item.subtitle = detail
        } else {
            item.title += "  ·  " + detail
        }
    }

    /// “in front · 83% left”
    static func detail(_ row: MenuState.Row, display: LimitDisplay) -> String {
        var parts: [String] = []
        switch row.status {
        case .front: parts.append(String(localized: "in front"))
        case .running: parts.append(String(localized: "running"))
        case .off: parts.append(String(localized: "not running"))
        case .starting: parts.append(String(localized: "starting…"))
        case .restarting: parts.append(String(localized: "restarting…"))
        case .working: parts.append(String(localized: "working…"))
        case .waiting(let n): parts.append(n > 1 ? String(localized: "waiting for you (\(String(n)))") : String(localized: "waiting for you"))
        }
        if let l = row.limits, display != .off {
            let five = l.fiveHourLeft
            if display == .both {
                if let five { parts.append(String(localized: "5 h: \(String(five))%")) }
                parts.append(String(localized: "week: \(String(l.weekLeft))%"))
            } else if let five, five <= UsageLimits.lowLimit, five < l.weekLeft {
                parts.append(String(localized: "\(String(five))% of 5 hours left"))         // the limit that ends the work first
            } else {
                parts.append(String(localized: "\(String(l.weekLeft))% left"))
            }
            if l.isStale() { parts.append(String(localized: "\(UsageLimits.age(l.at)) ago")) }
        }
        return parts.joined(separator: " · ")
    }

    private func addCommands() {
        let store = ProfileStore.shared
        let signIn = NSMenuItem(title: String(localized: "Sign In to a Profile"), action: nil, keyEquivalent: "")
        signIn.submenu = NSMenu()
        for p in store.profiles { signIn.submenu?.addItem(MenuAction(p.name) { LoginFlow.start(p) }) }
        menu.addItem(signIn)
        let manage = MenuAction(String(localized: "Manage Profiles…")) { Self.openManageWindow() }
        manage.keyEquivalent = ","
        menu.addItem(manage)

        let settings = NSMenuItem(title: String(localized: "Settings"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.addItem(MenuAction(String(localized: "Open at Login"), checked: store.launchAtLogin) { store.setLaunchAtLogin(!store.launchAtLogin) })
        sub.addItem(.separator())
        sub.addItem(choices(String(localized: "Limits in the Menu"), LimitDisplay.allCases.map { d in
            (d.menuTitle, LimitDisplay.current == d, { LimitDisplay.current = d })
        }))
        sub.addItem(choices(String(localized: "Language"), AppLanguage.allCases.map { l in
            (l.menuTitle, AppSettings.language == l, { if AppSettings.language != l { AppSettings.setLanguage(l, restart: true) } })
        }))
        sub.addItem(choices(String(localized: "Appearance"), AppAppearance.allCases.map { a in
            (a.menuTitle, AppSettings.appearance == a, { AppSettings.setAppearance(a) })
        }))
        sub.addItem(.separator())
        sub.addItem(MenuAction(String(localized: "Check for Claude++ Updates")) { SelfUpdate.checkIfDue(force: true) })
        sub.addItem(MenuAction(String(localized: "Offer New Versions from GitHub"), checked: SelfUpdate.enabled) { SelfUpdate.enabled.toggle() })
        settings.submenu = sub
        menu.addItem(settings)

        menu.addItem(.separator())
        // installed version, for information (a disabled item)
        let version = NSMenuItem(title: "Claude++ \(SelfUpdate.currentVersion)", action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        let quit = MenuAction(String(localized: "Quit Claude++")) { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func choices(_ title: String, _ options: [(String, Bool, @MainActor () -> Void)]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, on, pick) in options { sub.addItem(MenuAction(title, checked: on, pick)) }
        item.submenu = sub
        return item
    }

    /// The settings window belongs to SwiftUI, which opens it only from its own menu command (⌘,).
    static func openManageWindow() {
        NSApp.activate()
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu,
              let i = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," }) else {
            log.error("The settings command isn’t in the app menu")
            return
        }
        appMenu.performActionForItem(at: i)
    }
}

/// A menu item that runs a closure.
final class MenuAction: NSMenuItem {
    private var run: (@MainActor () -> Void)?

    convenience init(_ title: String, checked: Bool = false, _ run: @escaping @MainActor () -> Void) {
        self.init(title: title, action: #selector(fire), keyEquivalent: "")
        self.run = run
        target = self
        state = checked ? .on : .off
    }

    @objc private func fire() {
        // after the menu has closed: actions show windows and dialogs
        guard let run else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { run() } }
    }
}
