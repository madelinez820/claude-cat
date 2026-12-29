import AppKit
import MochiCore
import ServiceManagement

/// A window that can sit over the menu bar and never takes the keyboard.
final class PetPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false; backgroundColor = .clear; hidesOnDeactivate = false; isReleasedWhenClosed = false
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class PetController: NSObject, NSApplicationDelegate {
    private let panel = PetPanel(), view = PetView(), reader: SessionReader, hosts: SSHHosts, antigravity: AntigravityReader?
    private let tracker = MoodTracker()
    private let defaults = UserDefaults.standard
    private var state = PetState()
    private var catCenter = NSPoint.zero
    private var dragOffset: NSPoint?
    private var mutedUntil: Date?
    private var noteUntil = Date.distantPast
    private var director = Director()
    private var moveTimer: Timer?
    private var petUntil = Date.distantPast
    /// Where on the cat it is being held while dragged.
    private var held = (x: 60.0, y: 10.0)
    private var displayAsleep = false
    private var pollTimer: Timer?
    private var fadeTimer: Timer?

    private let claudeID = "com.anthropic.claudefordesktop"

    init(folder: URL, appFolder: URL?, hosts: SSHHosts, antigravity: AntigravityReader?) {
        reader = SessionReader(folder: folder, appFolder: appFolder); self.hosts = hosts; self.antigravity = antigravity
    }

    func applicationWillTerminate(_ note: Notification) { hosts.stop() }

    func applicationDidFinishLaunching(_ note: Notification) {
        state.docked = defaults.object(forKey: "docked") == nil || defaults.bool(forKey: "docked")
        catCenter = NSPoint(x: defaults.double(forKey: "catX"), y: defaults.double(forKey: "catY"))
        panel.contentView = view
        view.onHover = { [weak self] in self?.hover($0) }
        view.onDrag = { [weak self] in self?.drag(to: $0) }
        view.onDrop = { [weak self] in self?.drop() }
        view.onOpen = { [weak self] in self?.open($0) }
        view.onPet = { [weak self] in self?.petUntil = Date().addingTimeInterval(2.6) }
        view.makeMenu = { [weak self] in self?.menu() ?? NSMenu() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.place() }
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in self?.move() }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.displayAsleep = true; self?.move() }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.displayAsleep = false; self?.move() }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.hosts.retry() }
        workspace.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.move() }
        refresh(); place()
        panel.orderFrontRegardless()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    // MARK: Sessions

    private func refresh() {
        let inFront: Session.App? = switch NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
        case claudeID: .claude
        case AntigravityReader.appID: .antigravity
        default: nil
        }
        hosts.update()
        let others = [hosts.sessions(), antigravity?.read()].compactMap { $0 }
        var mood = tracker.update(reader.read(others: others.isEmpty ? nil : others.flatMap { $0 }), outOfReach: hosts.outOfReach(), inFront: inFront)
        if let until = mutedUntil {
            if until <= Date() { mutedUntil = nil }
            else if mood != .confused { mood = tracker.working.isEmpty ? .sleeping : .working }
        }
        if state.hovering, dragOffset == nil, !pointerInside { state.hovering = false; place(animated: true) }
        var next = state
        next.mood = mood
        next.rows = mood == .confused ? [] : tracker.waiting.map { .init(session: $0, kind: .waiting) }
            + tracker.finished.map { .init(session: $0, kind: .done) } + tracker.working.map { .init(session: $0, kind: .working) }
        next.unreachable = hosts.trouble().map { SSHHosts.shortName($0.host) } + (antigravity?.trouble == true ? [AntigravityLogo.mark] : [])
        if noteUntil <= Date() { next.note = nil }
        guard next != state else { return }
        state = next
        place(animated: true)
    }

    private func open(_ session: Session?) {
        guard let session else {
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: claudeID) {
                NSWorkspace.shared.openApplication(at: app, configuration: .init())
            }
            return
        }
        guard go(to: session) || session.host == nil else {
            // Nothing opened, so it still counts as news. Say where it is instead.
            state.note = .init(session: session.id, text: (session.inBackground ? "Runs in the background on " : "Open this one on ") + SSHHosts.shortName(session.host ?? ""))
            noteUntil = Date().addingTimeInterval(4)
            place()
            return
        }
        tracker.seen(session.id)
        state.hovering = false
        refresh(); place()
    }

    /// Whether anything came forward.
    private func go(to session: Session) -> Bool {
        // Antigravity has no link to one conversation, so this is as close as it gets.
        if session.app == .antigravity { return NSRunningApplication.runningApplications(withBundleIdentifier: AntigravityReader.appID).first?.activate() ?? false }
        return session.ways.contains { way in
            switch way {
            case .link(let url): return NSWorkspace.shared.open(url)
            case .process(let pid): return Self.bringForward(ownerOf: pid)
            // The Claude app keeps connections of its own to a host. Bringing it forward would only show whichever thread was open.
            case .sshWindow(let host): return SSHHosts.connections(to: host, in: Self.processList()).contains { Self.bringForward(ownerOf: $0, unless: claudeID) }
            }
        }
    }

    /// A terminal session has no link, so find the terminal app it is running in.
    private static func bringForward(ownerOf pid: Int32, unless skipped: String? = nil) -> Bool {
        var pid = pid
        for _ in 0..<12 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
                guard skipped == nil || app.bundleIdentifier != skipped else { return false }
                app.activate(); return true
            }
            var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
            var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return false }
            pid = info.kp_eproc.e_ppid
        }
        return false
    }

    /// The user's own processes and what they were started with, to find the ssh that leads to a host.
    private static func processList() -> String {
        let ps = Process(), output = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps"); ps.arguments = ["-xwwo", "pid=,command="]; ps.standardOutput = output
        guard (try? ps.run()) != nil else { return "" }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    // MARK: Placement

    private var notchScreen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } }

    /// The notch, or the top middle of the main screen on a Mac or display without one.
    private var notch: NSRect {
        if let s = notchScreen, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            return NSRect(x: l.maxX, y: s.frame.maxY - s.safeAreaInsets.top, width: r.minX - l.maxX, height: s.safeAreaInsets.top)
        }
        let f = (NSScreen.screens.first ?? NSScreen.main)?.frame ?? .zero
        return NSRect(x: f.midX, y: f.maxY - 34, width: 0, height: 34)
    }

    private func place(animated: Bool = false) {
        var frame: NSRect
        if state.docked {
            let n = notch
            view.layout_ = .docked(state, notch: n.size)
            let size = view.layout_.size
            frame = NSRect(x: state.showsPanel ? n.midX - size.width / 2 : n.maxX - size.width, y: n.maxY - size.height, width: size.width, height: size.height)
        } else {
            let cat = PetLayout.cat
            let near = NSScreen.screens.first { $0.frame.contains(catCenter) } ?? NSScreen.main ?? NSScreen.screens.first
            let area = near?.visibleFrame ?? .zero
            catCenter.x = min(max(catCenter.x, area.minX + cat.width / 2), area.maxX - cat.width / 2).rounded()
            catCenter.y = min(max(catCenter.y, area.minY + cat.height / 2), area.maxY - cat.height / 2).rounded()
            let catBox = NSRect(x: catCenter.x - cat.width / 2, y: catCenter.y - cat.height / 2, width: cat.width, height: cat.height)
            if state.showsPanel {
                let w = PetLayout.bubbleWidth, h = PetLayout.bubbleHeight(state) + PetLayout.gap
                let x = min(max(catCenter.x - w / 2, area.minX), area.maxX - w)
                let below = catBox.maxY + h > area.maxY
                view.layout_ = .floating(state, catX: catBox.minX - x, below: below)
                frame = NSRect(x: x, y: below ? catBox.minY - h : catBox.minY, width: w, height: cat.height + h)
            } else {
                view.layout_ = .floating(state, catX: 0, below: false)
                frame = catBox
            }
            let r = CatArt.reach
            frame = NSRect(x: frame.minX - r.left, y: frame.minY - r.bottom, width: frame.width + r.left + r.right, height: frame.height + r.top + r.bottom)
        }
        if animated, state.docked, state.showsPanel, !view.state.showsPanel { fadeIn() }
        view.state = state
        panel.hasShadow = false
        move()
        if animated, state.docked, panel.frame != frame, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.22; $0.timingFunction = CAMediaTimingFunction(name: .easeOut); panel.animator().setFrame(frame, display: true) }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    private var pointerInside: Bool {
        let mouse = NSEvent.mouseLocation, f = panel.frame
        return view.activeAreas.contains { $0.contains(NSPoint(x: mouse.x - f.minX, y: f.maxY - mouse.y)) }
    }

    private func hover(_ inside: Bool) {
        if inside { setHover(true); return }
        // The window changes size under the pointer, so check again once it has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, !self.pointerInside else { return }
            self.setHover(false)
        }
    }
    private func setHover(_ on: Bool) {
        guard state.hovering != on, dragOffset == nil else { return }
        state.hovering = on
        place(animated: true)
    }

    private func drag(to mouse: NSPoint) {
        if dragOffset == nil {
            // Coming out of the notch the cat hangs from the pointer; already floating, it stays where it was held.
            dragOffset = state.docked ? NSPoint(x: 0, y: -44) : NSPoint(x: catCenter.x - mouse.x, y: catCenter.y - mouse.y)
            held = (x: min(max(60 - dragOffset!.x, 0), 120), y: min(max(54 + dragOffset!.y, 0), 108))
            state.docked = false; state.hovering = false
        }
        catCenter = NSPoint(x: mouse.x + dragOffset!.x, y: mouse.y + dragOffset!.y)
        place()
    }
    private func drop() {
        dragOffset = nil
        let n = notch
        if abs(catCenter.x - n.midX) < n.width / 2 + 50, n.minY - catCenter.y < 80 { state.docked = true }
        save(); place()
    }
    private func save() {
        defaults.set(state.docked, forKey: "docked")
        defaults.set(catCenter.x, forKey: "catX"); defaults.set(catCenter.y, forKey: "catY")
    }

    // MARK: Movement

    /// Starts, slows or stops the animation to suit what is on screen, and shows the right pose at once.
    private func move() {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !still, !displayAsleep, panel.occlusionState.contains(.visible) || !panel.isVisible else {
            moveTimer?.invalidate(); moveTimer = nil
            if still {
                let loop = Director.still(state.mood), tiny = TinyLoop(loop)
                view.pose = loop.pose(at: loop.stillAt); view.tinyPose = tiny.pose(at: tiny.stillAt)
            }
            return
        }
        step()
        let rate = view.layout_.cat == nil ? TinyLoop(director.loop).rate : director.loop.rate
        guard moveTimer?.timeInterval != 1 / rate else { return }
        moveTimer?.invalidate()
        let t = Timer(timeInterval: 1 / rate, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2 / rate
        RunLoop.main.add(t, forMode: .common)
        moveTimer = t
    }
    private func tick() {
        if state.hovering, dragOffset == nil, !pointerInside { setHover(false); return }
        if step() { move() } // a new loop may need another speed
    }
    @discardableResult
    private func step() -> Bool {
        let now = Date()
        let touch: Director.Touch? = dragOffset != nil ? .dragging : petUntil > now ? .petted : state.hovering ? .hovering : nil
        let changed = director.update(state.mood, touch: touch, now: now)
        if let cat = view.layout_.cat {
            let mouse = NSEvent.mouseLocation, f = panel.frame
            let look = (x: Double(min(max((mouse.x - f.minX - cat.midX) / 80, -1), 1)), y: Double(min(max((f.maxY - mouse.y - cat.midY) / 60, -1), 1)))
            view.pose = director.pose(now: now, look: look, held: held)
        }
        if view.layout_.tinyCat != nil { view.tinyPose = director.tinyPose(now: now) }
        return changed
    }
    private func fadeIn() {
        fadeTimer?.invalidate(); fadeTimer = nil
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { view.contentAlpha = 1; return }
        view.contentAlpha = 0
        let start = Date()
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] t in
            let a = min(1, max(0, (Date().timeIntervalSince(start) - 0.10) / 0.16))
            self?.view.contentAlpha = a
            if a >= 1 { t.invalidate() }
        }
        RunLoop.main.add(t, forMode: .common)
        fadeTimer = t
    }

    // MARK: Menu

    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, on: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: ""); item.target = self; item.state = on ? .on : .off
        }
        add("Dock in Notch", #selector(toggleDock), on: state.docked)
        if let mutedUntil { add("Muted until \(mutedUntil.formatted(date: .omitted, time: .shortened))", #selector(toggleMute), on: true) }
        else { add("Mute for 1 Hour", #selector(toggleMute)) }
        add("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        add("SSH Hosts…", #selector(editHosts), on: !hosts.names.isEmpty)
        for (host, why) in hosts.trouble() {
            let item = menu.addItem(withTitle: "\(host): \(why)", action: nil, keyEquivalent: ""); item.isEnabled = false; item.indentationLevel = 1
        }
        menu.addItem(.separator())
        add("Quit claude-cat", #selector(quit))
        return menu
    }
    @objc private func toggleDock() {
        state.docked.toggle(); state.hovering = false
        if !state.docked, catCenter == .zero { let n = notch; catCenter = NSPoint(x: n.midX, y: n.minY - 120) }
        save(); place()
    }
    @objc private func toggleMute() { mutedUntil = mutedUntil == nil ? Date().addingTimeInterval(3600) : nil; refresh() }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSApp.activate(); NSAlert(error: error).runModal() }
    }
    @objc private func editHosts() {
        let alert = NSAlert()
        alert.messageText = "Watch Claude Code on other computers"
        alert.informativeText = "Type what you would put after “ssh”, with commas between computers. Each one has to let you in without a password."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = hosts.names.joined(separator: ", "); field.placeholderString = "devbox, me@example.com"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if NSApp.mainMenu == nil { NSApp.mainMenu = Self.editMenu() }
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        defaults.set(field.stringValue, forKey: Self.hostsKey)
        hosts.set(field.stringValue)
        refresh()
    }
    static let hostsKey = "sshHosts"
    /// Never seen, but without it ⌘V does nothing in a text field.
    private static func editMenu() -> NSMenu {
        let main = NSMenu(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return main
    }
    @objc private func quit() { NSApp.terminate(nil) }
}
