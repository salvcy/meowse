import AppKit
import Combine
import MeowseCore

/// The menu bar item. Items are built the first time the menu opens and
/// refreshed in `menuNeedsUpdate`, so nothing runs while the menu is closed
/// and a menu that's never opened costs nothing.
final class StatusMenuController: NSObject, NSMenuDelegate {

    private let store: SettingsStore
    private let awake: AwakeController
    private let updater: Updater
    private let lid: LidHold
    private var statusItem: NSStatusItem?

    var openSettings: () -> Void = {}
    var openUpdates: () -> Void = {}
    var requestPermission: () -> Void = {}
    var retryEngine: () -> Void = {}
    /// Runs when the menu opens, before items are refreshed.
    var willOpen: () -> Void = {}
    var trusted = false { didSet { updateIcon() } }
    var engineStatus: Engine.TapStatus = .off { didSet { updateIcon() } }
    /// Cached on settings changes; icon updates never query devices or rebuild the config.
    var configuration: EngineConfig { didSet { updateIcon() } }
    var pointerActive = false { didSet { if pointerActive != oldValue { updateIcon() } } }

    /// What the icon draws now; nil while it's hidden.
    private var shown: Look?
    private var eyesOpen = false
    /// Bumped to cancel a blink in progress.
    private var blink = 0
    private var updates: AnyCancellable?

    private let menu = NSMenu()
    private var permissionItem: NSMenuItem!
    private var engineFailedItem: NSMenuItem!
    private var permissionSeparator: NSMenuItem!
    private var scrollingRow: ToggleRow!
    private var smoothRow: ToggleRow!
    private var reverseRow: ToggleRow!
    private var keepAwakeRow: ToggleRow!
    private var pillsRow: PillsRow!
    private var untilRow: UntilRow!
    private var untilItem: NSMenuItem!
    private var optionsRow: DisclosureRow!
    private var optionItems: [NSMenuItem] = []
    private var displaySleepRow: ToggleRow!
    private var wiggleRow: ToggleRow!
    /// How long idle before a wiggle; shown only while Wiggle Cursor is on.
    private var wiggleEveryItem: NSMenuItem!
    private var intervalItems: [NSMenuItem] = []
    private var lidRow: ToggleRow!
    private var lidNote: NoteRow!
    private var lidNoteItem: NSMenuItem!
    private var updateItem: NSMenuItem!
    private var updateRow: ActionRow!

    init(store: SettingsStore, awake: AwakeController, updater: Updater, lid: LidHold) {
        self.store = store
        self.awake = awake
        self.updater = updater
        self.lid = lid
        configuration = EngineConfig(store.settings)
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        // A found update adds a dot. Changes are announced before they're made.
        updates = updater.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }
    }

    // MARK: - Visibility

    func setVisible(_ visible: Bool) {
        if visible, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.menu = menu
            statusItem = item
            updateIcon()
        } else if !visible, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            shown = nil
        }
    }

    private var pause: ScrollingPause? {
        ScrollingPause(trusted: trusted, enabled: store.settings.enabled, engine: engineStatus,
                       device: store.scrollDevice, touch: store.touchKind)
    }

    private var activity: MenuBarStatus {
        MenuBarStatus(configuration: configuration, pause: pause, trusted: trusted, engine: engineStatus,
                      pointerActive: pointerActive, awake: awake.isAwake, wiggling: awake.isWiggling)
    }

    /// The wheel shows only while scrolling is handled; the menu gives the
    /// reason when it isn't. Gray means Meowse is doing nothing at all: no
    /// scrolling, mouse shortcuts, applied pointer settings, Keep Awake or Wiggle Cursor.
    /// While a trackpad scrolls, the mouse becomes a trackpad with a paw on
    /// it, and Keep Awake shows the cat's face there instead of eyes.
    /// Changes fade, and the eyes blink open or shut, unless Reduce Motion is on.
    func updateIcon() {
        guard let button = statusItem?.button else { return }
        let activity = self.activity
        let dimmed = activity.dimmed
        var look = Look(eyes: awake.isAwake ? .open : .none, wiggling: awake.isWiggling,
                        update: updater.availableVersion != nil, wheel: activity.wheel)
        // Without the wheel above them, the eyes sit higher in the face. They
        // keep that height while they blink shut, too.
        if !activity.wheel { look.eyeLift = Look.liftedEyes }
        if activity.trackpad {
            look.pad = 1
            look.face = awake.isAwake ? 1 : 0
        }
        describe(button, activity: activity)

        let animate = shown != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let blinking = animate && awake.isAwake != eyesOpen
        eyesOpen = awake.isAwake
        blink += 1
        if animate, let shown, shown.pad != look.pad || (look.pad == 1 && shown.face != look.face) {
            // Mouse and trackpad turn into each other over eight frames; on
            // the trackpad, the paw and face scroll past each other over five.
            let id = blink
            let morph = shown.pad != look.pad
            let count = morph ? 8 : 5
            for i in 1...count {
                var frame = look
                let t = Double(i) / Double(count)
                if morph { frame.pad = shown.pad + (look.pad - shown.pad) * t }
                else { frame.face = shown.face + (look.face - shown.face) * t }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.035 * Double(i - 1)) { [weak self] in
                    guard let self, self.blink == id else { return }
                    self.show(frame, dimmed: dimmed, fade: false)
                }
            }
            return
        }
        let from = shown?.eyes == .open ? shown?.eyeLift : nil
        if !blinking, animate, look.eyes == .open, let from, from != look.eyeLift {
            // The eyes slide to their new height over four frames.
            let id = blink
            for i in 1...4 {
                var frame = look
                let t = Double(i) / 4
                frame.eyeLift = from + (look.eyeLift - from) * t * t * (3 - 2 * t)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.035 * Double(i - 1)) { [weak self] in
                    guard let self, self.blink == id else { return }
                    self.show(frame, dimmed: dimmed, fade: false)
                }
            }
            return
        }
        guard blinking else { return show(look, dimmed: dimmed, fade: animate) }

        // Opening, the eyes pass through closed and half open; closing, the reverse.
        let id = blink
        let steps: [Look.Eyes] = eyesOpen ? [.closed, .half, .open] : [.half, .closed, .none]
        for (i, eyes) in steps.enumerated() {
            var frame = look
            frame.eyes = eyes
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07 * Double(i)) { [weak self] in
                guard let self, self.blink == id else { return }
                self.show(frame, dimmed: dimmed, fade: false)
            }
        }
    }

    private func show(_ look: Look, dimmed: Bool, fade: Bool) {
        guard let button = statusItem?.button, look != shown || button.appearsDisabled != dimmed else { return }
        if fade, let layer = button.layer {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.2
            layer.add(transition, forKey: nil)
        }
        // Drawn each time rather than kept: it changes rarely, and each kept
        // look would hold its own bitmap.
        button.image = Self.makeIcon(look)
        button.appearsDisabled = dimmed
        shown = look
    }

    /// The tooltip and VoiceOver say what the icon shows. A timed Keep Awake
    /// gives its end time, which never needs updating.
    private func describe(_ button: NSStatusBarButton, activity: MenuBarStatus) {
        var lines = ["Meowse", String(localized: "Scrolling: \(activity.scrollingLabel)", comment: "Menu bar icon tooltip")]
        if activity.shortcuts { lines.append(String(localized: "Mouse shortcuts: On", comment: "Menu bar icon tooltip")) }
        if activity.pointer { lines.append(String(localized: "Pointer settings: Applied", comment: "Menu bar icon tooltip: Meowse's pointer speed or curve is in use")) }
        if awake.isAwake {
            lines.append(awake.awakeUntil.map { String(localized: "Keeping awake until \($0.formatted(date: .omitted, time: .shortened))") }
                         ?? String(localized: "Keeping awake"))
        }
        if awake.isWiggling { lines.append(String(localized: "Wiggling the cursor when idle")) }
        if let version = updater.availableVersion { lines.append(String(localized: "Meowse \(version) is available")) }
        let tip = lines.joined(separator: "\n")
        guard button.toolTip != tip else { return }
        button.toolTip = tip
        button.setAccessibilityLabel(lines.joined(separator: ", "))
    }

    // MARK: - Building

    /// Every row is drawn by Meowse (MenuRows.swift), so they share one grid.
    /// Scrolling's switch is its pause, and its options are checked on the
    /// right. Under Awake, each feature is one row with a switch, and Keep
    /// Awake's length is set on a slider right under it. Wiggle's interval and whether
    /// the display may sleep are set in Settings.
    private func buildMenu() {
        permissionItem = action(ActionRow(String(localized: "Allow Accessibility Access…"), symbol: "exclamationmark.triangle.fill") { [weak self] in
            self?.requestPermission()
        })
        engineFailedItem = action(ActionRow(String(localized: "Scrolling Didn’t Start: Retry"), symbol: "exclamationmark.triangle.fill") { [weak self] in
            self?.retryEngine()
        })
        permissionSeparator = .separator()
        menu.addItem(permissionItem)
        menu.addItem(engineFailedItem)
        menu.addItem(permissionSeparator)

        scrollingRow = ToggleRow(String(localized: "Scrolling", comment: "Settings tab, and a menu section header with a switch"))
        // Room for its longest status, so none is cut short in any language.
        scrollingRow.reserve(details: [ScrollingPause.waitingForAccess, .failed, .idle(.trackpad), .idle(.magicMouse)].map(\.label)
            + [String(localized: "Nothing enabled", comment: "Scrolling status: no scrolling feature is turned on")])
        scrollingRow.onToggle = { [weak self] on in
            self?.store.settings.enabled = on
            self?.refresh()
        }
        smoothRow = ToggleRow(String(localized: "Smooth Scrolling"), symbol: "scroll", accessory: .check)
        smoothRow.onToggle = { [weak self] on in self?.store.settings.smooth = on }
        reverseRow = ToggleRow(String(localized: "Reverse Direction"), symbol: "arrow.up.arrow.down", accessory: .check)
        reverseRow.onToggle = { [weak self] on in
            self?.store.settings.reverseVertical = on
            self?.store.settings.reverseHorizontal = on
        }
        [scrollingRow, smoothRow, reverseRow].forEach { menu.addItem(viewItem($0)) }

        menu.addItem(.separator())
        menu.addItem(viewItem(ToggleRow(String(localized: "Awake", comment: "Menu section header"), accessory: .none)))
        buildAwake()

        menu.addItem(.separator())
        let settings = action(ActionRow(String(localized: "Settings…"), symbol: "gearshape", shortcut: "⌘,") { [weak self] in self?.openSettings() })
        settings.keyEquivalent = ","
        settings.action = #selector(settingsClicked)
        menu.addItem(settings)
        // Shown only once an update has been found.
        updateRow = ActionRow(String(localized: "Update Meowse…"), symbol: "arrow.down.circle", badge: String(localized: "New", comment: "Badge on the update menu item")) { [weak self] in self?.openUpdates() }
        updateItem = action(updateRow)
        updateItem.isHidden = true
        menu.addItem(updateItem)
        let quit = action(ActionRow(String(localized: "Quit Meowse"), symbol: "power", shortcut: "⌘Q") { NSApp.terminate(nil) })
        quit.keyEquivalent = "q"
        quit.action = #selector(NSApplication.terminate(_:))
        quit.target = nil
        menu.addItem(quit)
    }

    /// Keep Awake's switch runs it until turned off; a pill runs it for a set
    /// time, and Until… to a chosen time. Its Options, set once and left
    /// alone, are whether the display may sleep and running with the lid
    /// closed. Wiggle Cursor comes after, a feature of its own.
    private func buildAwake() {
        keepAwakeRow = ToggleRow(String(localized: "Keep Awake"), symbol: "cup.and.saucer")
        let late = Calendar.current.date(bySettingHour: 22, minute: 45, second: 0, of: Date()) ?? Date()
        keepAwakeRow.reserve(details: [Awake.remainingLabel(119 * 60),
                                       String(localized: "Until \(late.formatted(date: .omitted, time: .shortened))")])
        keepAwakeRow.onToggle = { [weak self] on in
            guard let self else { return }
            on ? self.awake.startAwake(duration: 0, allowDisplaySleep: self.store.settings.awakeAllowDisplaySleep)
               : self.awake.stopAwake()
            self.closeUntil()
            self.refresh()
        }
        menu.addItem(viewItem(keepAwakeRow))

        pillsRow = PillsRow()
        pillsRow.onPick = { [weak self] length in
            guard let self else { return }
            self.awake.startAwake(duration: length, allowDisplaySleep: self.store.settings.awakeAllowDisplaySleep)
            self.closeUntil()
            self.refresh()
        }
        pillsRow.onStop = { [weak self] in
            self?.awake.stopAwake()
            self?.refresh()
        }
        pillsRow.onUntil = { [weak self] in
            guard let self else { return }
            self.untilItem.isHidden ? self.openUntil() : self.closeUntil()
        }
        menu.addItem(viewItem(pillsRow))

        untilRow = UntilRow()
        untilRow.onStart = { [weak self] end in
            guard let self else { return }
            self.awake.startAwake(until: end, allowDisplaySleep: self.store.settings.awakeAllowDisplaySleep)
            self.closeUntil()
            self.refresh()
        }
        untilItem = viewItem(untilRow)
        untilItem.isHidden = true
        menu.addItem(untilItem)

        optionsRow = DisclosureRow(String(localized: "Options", comment: "Shows more Keep Awake options"))
        optionsRow.reserve(details: [String(localized: "\(2) on", comment: "How many Options switches are on: “1 on”")])
        optionsRow.isOpen = UserDefaults.standard.bool(forKey: Self.optionsOpenKey)
        optionsRow.onToggle = { [weak self] open in
            UserDefaults.standard.set(open, forKey: Self.optionsOpenKey)
            self?.optionItems.forEach { $0.isHidden = !open }
            self?.refresh()  // the lid's note shows only when it has something to say
        }
        menu.addItem(viewItem(optionsRow))

        displaySleepRow = ToggleRow(String(localized: "Allow Display to Sleep"), symbol: "display", accessory: .check, indented: true)
        displaySleepRow.onToggle = { [weak self] on in
            self?.store.settings.awakeAllowDisplaySleep = on  // AppDelegate updates a running session
            self?.refresh()
        }
        lidRow = ToggleRow(String(localized: "Run With Lid Closed"), symbol: "laptopcomputer", accessory: .check, indented: true)
        lidRow.onToggle = { [weak self] on in
            self?.store.settings.awakeLidClosed = on  // AppDelegate asks for the helper's approval
            self?.refresh()
        }
        // Says what's keeping Run With Lid Closed from working, under it.
        lidNote = NoteRow(indented: true)
        lidNote.onClick = { [weak self] in self?.lid.openApproval() }
        lidNoteItem = viewItem(lidNote)
        optionItems = [displaySleepRow, lidRow].map(viewItem)
        optionItems.forEach {
            $0.isHidden = !optionsRow.isOpen
            menu.addItem($0)
        }
        menu.addItem(lidNoteItem)

        wiggleRow = ToggleRow(String(localized: "Wiggle Cursor"), symbol: "cursorarrow.motionlines")
        wiggleRow.onToggle = { [weak self] on in
            guard let self else { return }
            on ? self.awake.startWiggle(interval: self.store.settings.wiggleInterval) : self.awake.stopWiggle()
            self.refresh()
        }
        menu.addItem(viewItem(wiggleRow))

        let intervals = NSMenu()
        intervals.autoenablesItems = false
        for seconds in Awake.wiggleIntervals {
            let i = NSMenuItem(title: Awake.intervalLabel(seconds), action: #selector(pickInterval(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = seconds
            intervalItems.append(i)
            intervals.addItem(i)
        }
        wiggleEveryItem = viewItem(SubmenuRow(String(localized: "Wiggle When Idle For"), symbol: "hourglass", indented: true))
        wiggleEveryItem.submenu = intervals
        menu.addItem(wiggleEveryItem)
    }

    @objc private func pickInterval(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        store.settings.wiggleInterval = seconds  // AppDelegate restarts the running wiggle
    }

    private static let optionsOpenKey = "menu.optionsOpen"

    private func openUntil() {
        untilRow.reset()
        untilItem.isHidden = false
        pillsRow.isPicking = true
    }

    private func closeUntil() {
        untilItem?.isHidden = true
        pillsRow?.isPicking = false
    }

    func menuDidClose(_ menu: NSMenu) {
        closeUntil()
    }

    /// The lid helper's state changed, e.g. it now holds.
    func lidChanged() {
        refresh()
    }

    private func viewItem(_ view: NSView) -> NSMenuItem {
        let i = NSMenuItem()
        i.view = view
        return i
    }

    /// The item keeps the row's title, so the menu can match its shortcut.
    private func action(_ row: ActionRow) -> NSMenuItem {
        let i = viewItem(row)
        i.title = row.titleText
        i.target = self
        return i
    }

    // MARK: - Refresh

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu.items.isEmpty { buildMenu() }
        willOpen()
        let engineFailed = trusted && engineStatus == .failed
        permissionItem.isHidden = trusted
        engineFailedItem.isHidden = !engineFailed
        permissionSeparator.isHidden = trusted && !engineFailed

        let update = updater.availableVersion
        updateItem.isHidden = update == nil
        if let update { updateRow.setTitle(String(localized: "Update to Meowse \(update)…")) }
        refresh()
    }

    /// Also run after a switch is flipped, since the menu stays open.
    private func refresh() {
        guard scrollingRow != nil else { return }
        let s = store.settings
        // Explain the missing wheel even while another feature keeps the icon full.
        scrollingRow.isOn = s.enabled
        scrollingRow.detailText = !s.enabled || activity.wheel ? "" : activity.scrollingLabel
        smoothRow.isOn = s.smooth
        // Mixed when Settings reverses only one direction; a click turns both on.
        reverseRow.isOn = s.reverseVertical && s.reverseHorizontal
        reverseRow.isMixed = s.reverseVertical != s.reverseHorizontal
        smoothRow.isEnabled = s.enabled
        reverseRow.isEnabled = s.enabled

        keepAwakeRow.isOn = awake.isAwake
        keepAwakeRow.setSymbol(awake.isAwake ? "cup.and.heat.waves" : "cup.and.saucer")
        keepAwakeRow.detailSymbol = nil
        switch awake.session {
        case .length?: keepAwakeRow.detailText = awake.awakeRemaining.map(Awake.remainingLabel) ?? ""
        case .until(let end)?: keepAwakeRow.detailText = String(localized: "Until \(end.formatted(date: .omitted, time: .shortened))")
        case .indefinite?:
            keepAwakeRow.detailText = ""
            keepAwakeRow.detailSymbol = "infinity"  // on with no end
        case nil: keepAwakeRow.detailText = ""
        }
        pillsRow.session = awake.session

        displaySleepRow.isOn = s.awakeAllowDisplaySleep
        wiggleRow.isOn = awake.isWiggling
        wiggleEveryItem.isHidden = !awake.isWiggling
        for i in intervalItems {
            i.state = (i.representedObject as? TimeInterval) == s.wiggleInterval ? .on : .off
        }
        // Collapsed, Options says how many of its switches are on.
        let on = [s.awakeAllowDisplaySleep, s.awakeLidClosed].filter { $0 }.count
        optionsRow.detailText = optionsRow.isOpen || on == 0 ? "" : String(localized: "\(on) on", comment: "How many Options switches are on: “1 on”")

        lidRow.isOn = s.awakeLidClosed
        var note = ""
        if s.awakeLidClosed {
            if lid.needsApproval {
                note = String(localized: "Needs permission")
                lidNote.set(note, action: String(localized: "Open Settings"))
            } else if lid.state == .lowBattery {
                note = String(localized: "Off while the battery is low")
                lidNote.set(note)
            } else if lid.state == .failed {
                note = String(localized: "Couldn’t start", comment: "Run With Lid Closed status")
                lidNote.set(note, action: String(localized: "Open Settings"))
            }
        }
        lidNoteItem.isHidden = note.isEmpty || !optionsRow.isOpen
        // Closed, Options carries the note instead.
        if !optionsRow.isOpen && !note.isEmpty { optionsRow.detailText = note }
    }

    // MARK: - Actions

    @objc private func settingsClicked() { openSettings() }

    // MARK: - Icon

    /// The eyes open while Keep Awake is on, motion lines show Wiggle, a
    /// dot means an update is waiting, and the wheel shows scrolling is on.
    private struct Look: Equatable {
        enum Eyes { case none, closed, half, open }
        var eyes = Eyes.none
        var wiggling = false
        var update = false
        var wheel = true
        /// How far the eyes sit above their place under the wheel, in the
        /// outline's 24-unit grid.
        var eyeLift = 0.0
        static let liftedEyes = 1.7
        /// 0 is the mouse and 1 the trackpad; between them, frames of the change.
        var pad = 0.0
        /// On the trackpad, 0 shows the paw and 1 the face; between them, the
        /// two scroll past each other.
        var face = 0.0
    }

    // The trackpad, in the same 24-unit grid as the mouse.
    // As tall as the mouse with its ears, so it matches the menu bar's other
    // icons. The paw and face were drawn for a pad 13.5 tall and scale with it.
    private static let padRect = NSRect(x: 1.4, y: 3.5, width: 21.2, height: 16)
    private static let padRadius = 3.1
    private static let padScale: CGFloat = 16 / 13.5

    /// A paw print centered on (0, 0).
    private static func paw() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 12, y: 12.2))
        p.curve(to: NSPoint(x: 15.4, y: 15.6), controlPoint1: NSPoint(x: 14.2, y: 12.2), controlPoint2: NSPoint(x: 15.6, y: 14.4))
        p.curve(to: NSPoint(x: 12, y: 16.5), controlPoint1: NSPoint(x: 15.2, y: 16.7), controlPoint2: NSPoint(x: 13.8, y: 16.5))
        p.curve(to: NSPoint(x: 8.6, y: 15.6), controlPoint1: NSPoint(x: 10.2, y: 16.5), controlPoint2: NSPoint(x: 8.8, y: 16.7))
        p.curve(to: NSPoint(x: 12, y: 12.2), controlPoint1: NSPoint(x: 8.4, y: 14.4), controlPoint2: NSPoint(x: 9.8, y: 12.2))
        p.close()
        for (x, y, ry) in [(8.6, 11.1, 1.3), (10.75, 9.4, 1.35), (13.25, 9.4, 1.35), (15.4, 11.1, 1.3)] {
            p.append(NSBezierPath(ovalIn: NSRect(x: x - 1.05, y: y - ry, width: 2.1, height: 2 * ry)))
        }
        let bounds = p.bounds
        p.transform(using: AffineTransform(translationByX: -bounds.midX, byY: -bounds.midY))
        return p
    }

    /// What sits on the trackpad: the paw, or the face (ears in one stroke,
    /// and the eyes) while Keep Awake is on. Both are drawn around (x, y).
    private static func padContent(face: Bool, x: CGFloat, y: CGFloat, size: CGFloat,
                                   fit: (NSBezierPath) -> NSBezierPath) {
        guard size > 0.01 else { return }
        let size = size * padScale
        if !face {
            let p = paw()
            var t = AffineTransform(translationByX: x, byY: y - 0.35 * padScale)
            t.scale(size)
            p.transform(using: t)
            fit(p).fill()
            return
        }
        let ears = NSBezierPath()
        let points: [(CGFloat, CGFloat)] = [(-4, 1.85), (-4.6, -3.15), (-1.4, -1.15), (1.4, -1.15), (4.6, -3.15), (4, 1.85)]
        for (i, (px, py)) in points.enumerated() {
            let point = NSPoint(x: x + px * size, y: y - 0.1 * padScale + py * size)
            if i == 0 { ears.move(to: point) } else { ears.line(to: point) }
        }
        fit(ears)
        ears.lineWidth = 1.3 * 0.8
        ears.lineCapStyle = .round
        ears.lineJoinStyle = .round
        ears.stroke()
        for dx in [-1.7, 1.7] as [CGFloat] {
            let r = 0.9 * size
            fit(NSBezierPath(ovalIn: NSRect(x: x + dx * size - r, y: y - 0.1 * padScale + 2.25 * size - r, width: 2 * r, height: 2 * r))).fill()
        }
    }

    /// A mouse with cat ears, from the website's 24-unit outline scaled to the
    /// 16 pt height of a menu bar symbol. Every look has the same size, so the
    /// glyph stays put as they change.
    /// The trackpad, or a frame of the mouse turning into it: the body
    /// stretches while the ears and wheel draw in, then the paw (or face)
    /// stamps down a touch large and settles. No motion lines here for now.
    private static func drawTrackpad(_ look: Look, fit: (NSBezierPath) -> NSBezierPath) {
        func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }
        let s = smooth(min(1, look.pad / 0.55))
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * s }
        let pad = padRect
        let body = NSRect(x: mix(6.5, pad.minX), y: mix(4.5, pad.minY), width: mix(11, pad.width), height: mix(16, pad.height))
        let radius = mix(5.5, padRadius)
        let glyph = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
        let e = 1 - s  // the ears and wheel shrink into the top edge
        if e > 0.02 {
            for side in [1.0, -1.0] {
                func x(_ v: Double) -> Double { 12 + (v - 12) * side }
                let base = NSPoint(x: x(9.25), y: body.minY + 0.6)
                func toward(_ px: Double, _ py: Double) -> NSPoint {
                    NSPoint(x: base.x + (px - base.x) * e, y: base.y + (py - base.y) * e)
                }
                glyph.move(to: toward(x(8.5), 5.5))
                glyph.line(to: toward(x(7), 2.5))
                glyph.line(to: toward(x(10), 4.5))
            }
            if look.wheel {
                glyph.move(to: NSPoint(x: 12, y: body.minY))
                glyph.line(to: NSPoint(x: 12, y: body.minY + 5 * e))
            }
        }
        fit(glyph)
        glyph.lineWidth = 1.6 * 0.8
        glyph.lineCapStyle = .round
        glyph.lineJoinStyle = .round
        glyph.stroke()

        if look.pad < 1 {
            guard look.pad > 0.4 else { return }
            let b = (look.pad - 0.4) / 0.6
            padContent(face: look.face > 0.5, x: 12, y: pad.midY, size: (1.3 - 0.3 * smooth(b)) * min(1, b * 2.2), fit: fit)
            return
        }
        // The paw and the face scroll up past each other inside the pad.
        NSGraphicsContext.saveGraphicsState()
        fit(NSBezierPath(roundedRect: pad.insetBy(dx: 1.45, dy: 1.45), xRadius: 1.3, yRadius: 1.3)).addClip()
        let f = smooth(look.face)
        if f < 1 { padContent(face: false, x: 12, y: pad.midY - 11.5 * f, size: 1, fit: fit) }
        if f > 0 { padContent(face: true, x: 12, y: pad.midY + 11.5 * (1 - f), size: 1, fit: fit) }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func makeIcon(_ look: Look) -> NSImage {
        @discardableResult func fit(_ path: NSBezierPath) -> NSBezierPath {
            path.transform(using: AffineTransform(scale: 0.8))
            path.transform(using: AffineTransform(translationByX: 0.4, byY: -0.2))
            return path
        }
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            NSColor.black.set()
            if look.pad > 0 {
                drawTrackpad(look, fit: fit)
            } else {
                let glyph = NSBezierPath(roundedRect: NSRect(x: 6.5, y: 4.5, width: 11, height: 16), xRadius: 5.5, yRadius: 5.5)
                for ear in [[(8.5, 5.5), (7.0, 2.5), (10.0, 4.5)], [(15.5, 5.5), (17.0, 2.5), (14.0, 4.5)]] {
                    glyph.move(to: NSPoint(x: ear[0].0, y: ear[0].1))
                    glyph.line(to: NSPoint(x: ear[1].0, y: ear[1].1))
                    glyph.line(to: NSPoint(x: ear[2].0, y: ear[2].1))
                }
                // The wheel: shorter with eyes, to leave them room.
                if look.wheel {
                    glyph.move(to: NSPoint(x: 12, y: 4.5))
                    glyph.line(to: NSPoint(x: 12, y: look.eyes == .none ? 9.5 : 8))
                }
                fit(glyph)
                glyph.lineWidth = 1.6 * 0.8
                glyph.lineCapStyle = .round
                glyph.lineJoinStyle = .round
                glyph.stroke()

                for x in [9.75, 14.25] {
                    switch look.eyes {
                    case .none:
                        break
                    case .open:
                        fit(NSBezierPath(ovalIn: NSRect(x: x - 1, y: 12 - look.eyeLift, width: 2, height: 2))).fill()
                    case .half:
                        fit(NSBezierPath(ovalIn: NSRect(x: x - 1, y: 12.55 - look.eyeLift, width: 2, height: 0.9))).fill()
                    case .closed:
                        let lid = NSBezierPath(), y = 12.8 - look.eyeLift
                        lid.move(to: NSPoint(x: x - 1.25, y: y))
                        lid.curve(to: NSPoint(x: x + 1.25, y: y),
                                  controlPoint1: NSPoint(x: x - 0.6, y: y + 1), controlPoint2: NSPoint(x: x + 0.6, y: y + 1))
                        fit(lid)
                        lid.lineWidth = 0.95
                        lid.lineCapStyle = .round
                        lid.stroke()
                    }
                }
                if look.wiggling {
                    // Speed lines trailing the mouse, longest in the middle.
                    for (y, length) in [(7.0, 2.6), (10.0, 3.4), (13.0, 2.6)] {
                        let line = NSBezierPath()
                        line.move(to: NSPoint(x: 1.2, y: y))
                        line.line(to: NSPoint(x: 1.2 + length, y: y))
                        line.lineWidth = 1.1
                        line.lineCapStyle = .round
                        line.stroke()
                    }
                }
            }
            if look.update {
                let dot = NSRect(x: 15.4, y: 0.4, width: 4.4, height: 4.4)
                // Clear a ring around the dot so it stands apart from the ear.
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.1, dy: -1.1)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Meowse"
        return image
    }
}
