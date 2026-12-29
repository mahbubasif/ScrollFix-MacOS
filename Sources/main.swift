// ScrollFix — fixes glitchy mouse wheels and makes them scroll smoothly.
//
// How it works:
//   A CGEventTap at the HID level (before any app sees the event) takes each notch of the wheel.
//   WheelFilter drops ticks that go the wrong way, then Glide turns the good ones into a smooth
//   pixel-by-pixel scroll, which is posted in place of the original event.
//
//   Trackpads / Magic Mouse (continuous scroll events) are never touched.

import Cocoa
import ApplicationServices
import ServiceManagement

// MARK: - Settings

struct Preset {
    let name: String
    let value: Double
}

let notchPresets: [Preset] = [   // pixels per wheel notch
    Preset(name: "Short", value: 50),
    Preset(name: "Medium", value: 90),
    Preset(name: "Long", value: 140),
]

let glidePresets: [Preset] = [   // seconds, see Glide.timeConstant
    Preset(name: "Crisp", value: 0.06),
    Preset(name: "Medium", value: 0.10),
    Preset(name: "Floaty", value: 0.16),
]

enum Keys {
    static let enabled = "enabled"
    static let strength = "strength"
    static let smooth = "smooth"
    static let notch = "notch"
    static let glide = "glide"
    static let rawApps = "appsWithoutSmoothing"
}

// MARK: - Smooth scrolling

/// Plays a Glide on screen, one scroll event per display refresh. Idle when nothing is moving.
final class SmoothScroller {
    private(set) var glide = Glide(timeConstant: 0.1)
    private var link: CVDisplayLink?
    private var lastFrame = 0.0
    private let source: CGEventSource?

    var timeConstant: Double {
        get { glide.timeConstant }
        set { glide.timeConstant = newValue }
    }

    init() {
        source = CGEventSource(stateID: .privateState)
        source?.localEventsSuppressionInterval = 0   // never hold up the real mouse and keyboard
    }

    func add(_ pixels: Double) {
        glide.add(pixels)
        guard link == nil else { return }
        lastFrame = CACurrentMediaTime()
        CVDisplayLinkCreateWithActiveCGDisplays(&link)
        guard let link else {   // no display to sync with: scroll in one go
            post(glide.step(.infinity))
            return
        }
        CVDisplayLinkSetOutputHandler(link) { [weak self] _, _, _, _, _ in
            DispatchQueue.main.async { self?.frame() }
            return kCVReturnSuccess
        }
        CVDisplayLinkStart(link)
    }

    func stop() {
        glide.stop()
        if let link { CVDisplayLinkStop(link) }
        link = nil
    }

    private func frame() {
        guard link != nil else { return }   // a frame that was queued before stop()
        let now = CACurrentMediaTime()
        let dt = min(now - lastFrame, 0.05)
        lastFrame = now
        post(glide.step(dt))
        if !glide.isMoving { stop() }
    }

    private func post(_ pixels: Int) {
        guard pixels != 0,
              let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(clamping: pixels), wheel2: 0, wheel3: 0) else { return }
        event.flags = []   // pressing ⌘ or ⌃ mid-glide must not turn it into a zoom
        event.post(tap: .cgSessionEventTap)   // past our own HID-level tap
    }
}

// MARK: - Wheel events

final class ScrollEngine {
    var enabled = true { didSet { scroller.stop() } }
    var smooth = true { didSet { scroller.stop() } }
    var notch = 90.0
    var filter = WheelFilter<CGEvent>(strength: strengths[1])
    let scroller = SmoothScroller()

    /// The last few hundred ticks, for "Copy Scroll Log". Kept in memory only.
    private(set) var log: [String] = []
    private var lastTick = 0.0

    private var tap: CFMachPort?

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        if tap != nil { return true }
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                let me = Unmanaged<ScrollEngine>.fromOpaque(refcon!).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else { return false }

        self.tap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS disables taps that are slow or on user input; just turn it back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let pass = Unmanaged.passUnretained(event)
        guard enabled, type == .scrollWheel else { return pass }

        // Only physical notched wheels; leave trackpads / Magic Mouse alone.
        if event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 { return pass }

        let points = verticalPoints(event)
        if points == 0 { return pass }   // horizontal-only event (tilt wheel) — not our business
        let now = CACurrentMediaTime()

        // Keep a copy: the system reuses `event` once we return, but a held tick is needed later.
        let good = filter.feed(event.copy() ?? event, direction: points > 0 ? 1 : -1, now: now)
        record(points: points, now: now, delivered: good.count)
        if good.isEmpty { return nil }

        // ⌃/⌘/⇧/⌥ + wheel means zoom, sideways scroll and so on; apps expect plain ticks for those.
        let modifiers: CGEventFlags = [.maskControl, .maskCommand, .maskShift, .maskAlternate]
        if smooth && event.flags.isDisjoint(with: modifiers) {
            for tick in good {
                let p = verticalPoints(tick)
                scroller.add(glideDistance(points: p, direction: p > 0 ? 1 : -1, notch: notch))
            }
            return nil   // replaced by the glide
        }

        scroller.stop()
        for tick in good.dropLast() { tick.post(tap: .cgSessionEventTap) }   // the ones we held back
        return pass
    }

    private func verticalPoints(_ event: CGEvent) -> Double {
        let points = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        if points != 0 { return points }
        let lines = event.getDoubleValueField(.scrollWheelEventDeltaAxis1)
        if lines != 0 { return lines }
        return event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
    }

    private func record(points: Double, now: Double, delivered: Int) {
        let gap = lastTick == 0 ? 0 : Int((now - lastTick) * 1000)
        lastTick = now
        let verdict = delivered == 0 ? "held" : (delivered == 1 ? "ok" : "ok, replayed \(delivered - 1)")
        log.append("+\(gap) ms\t\(points > 0 ? "up" : "down")\t\(points)\t\(verdict)")
        if log.count > 600 { log.removeFirst(100) }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let engine = ScrollEngine()
    let defaults = UserDefaults.standard
    var statusItem: NSStatusItem!
    var permissionTimer: Timer?
    var runningApps: NSKeyValueObservation?

    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let statsLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let enabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "e")
    let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    let permissionItem = NSMenuItem(title: "Grant Accessibility Permission…", action: #selector(openAccessibility), keyEquivalent: "")
    let smoothItem = NSMenuItem(title: "Smooth Scrolling", action: #selector(toggleSmooth), keyEquivalent: "")
    let appItem = NSMenuItem(title: "", action: #selector(toggleApp), keyEquivalent: "")
    let mosLine = NSMenuItem(title: "⚠︎ Mos is running, so smoothing is paused", action: nil, keyEquivalent: "")
    let quitMosItem = NSMenuItem(title: "Quit Mos and Smooth Here", action: #selector(quitMos), keyEquivalent: "")
    var strengthItems: [NSMenuItem] = []
    var notchItems: [NSMenuItem] = []
    var glideItems: [NSMenuItem] = []

    /// Mos smooths scrolling too. Two smoothers on one wheel fight, so ours steps aside for it.
    let mosID = "com.caldis.Mos"
    var mos: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: mosID).first { !$0.isTerminated }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [
            Keys.enabled: true, Keys.strength: "Normal",
            Keys.smooth: true, Keys.notch: "Medium", Keys.glide: "Medium",
        ])
        engine.enabled = defaults.bool(forKey: Keys.enabled)
        loadPresets()

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(updateSmoothing),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Launch/quit notifications skip menu-bar apps such as Mos; this list doesn't.
        runningApps = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateSmoothing() }
        }
        updateSmoothing()

        buildMenu()
        tryStart(prompt: true)
    }

    func loadPresets() {
        func pick(_ presets: [Preset], _ key: String) -> Double {
            (presets.first { $0.name == defaults.string(forKey: key) } ?? presets[1]).value
        }
        engine.filter.strength = strengths.first { $0.name == defaults.string(forKey: Keys.strength) } ?? strengths[1]
        engine.notch = pick(notchPresets, Keys.notch)
        engine.scroller.timeConstant = pick(glidePresets, Keys.glide)
    }

    var rawApps: [String] { defaults.stringArray(forKey: Keys.rawApps) ?? [] }

    /// Decides whether to smooth right now: switched on, no Mos, and not an app the user excluded.
    @objc func updateSmoothing() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let smooth = defaults.bool(forKey: Keys.smooth) && mos == nil && !rawApps.contains(front)
        if engine.smooth != smooth { engine.smooth = smooth }
    }

    func submenu(_ title: String, names: [String], action: Selector) -> (NSMenuItem, [NSMenuItem]) {
        let menu = NSMenu()
        let items = names.map { name in
            let item = NSMenuItem(title: name, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = name
            menu.addItem(item)
            return item
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = menu
        return (parent, items)
    }

    func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self

        statusLine.isEnabled = false
        statsLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(statsLine)
        menu.addItem(permissionItem)
        mosLine.isEnabled = false
        menu.addItem(mosLine)
        quitMosItem.target = self
        menu.addItem(quitMosItem)
        menu.addItem(.separator())

        enabledItem.target = self
        menu.addItem(enabledItem)

        let (strengthMenu, strengthItems) = submenu("Filter Strength", names: strengths.map(\.name), action: #selector(pickStrength(_:)))
        self.strengthItems = strengthItems
        menu.addItem(strengthMenu)
        menu.addItem(.separator())

        smoothItem.target = self
        menu.addItem(smoothItem)
        appItem.target = self
        menu.addItem(appItem)
        let (notchMenu, notchItems) = submenu("Scroll Distance", names: notchPresets.map(\.name), action: #selector(pickNotch(_:)))
        self.notchItems = notchItems
        menu.addItem(notchMenu)
        let (glideMenu, glideItems) = submenu("Glide", names: glidePresets.map(\.name), action: #selector(pickGlide(_:)))
        self.glideItems = glideItems
        menu.addItem(glideMenu)
        menu.addItem(.separator())

        loginItem.target = self
        menu.addItem(loginItem)
        permissionItem.target = self

        menu.addItem(.separator())
        let reset = NSMenuItem(title: "Restart Filter", action: #selector(restart), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        let copyLog = NSMenuItem(title: "Copy Scroll Log", action: #selector(copyLog), keyEquivalent: "")
        copyLog.target = self
        menu.addItem(copyLog)
        menu.addItem(NSMenuItem(title: "Quit ScrollFix", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
        refreshUI()
    }

    func refreshUI() {
        let running = engine.isRunning
        let active = running && engine.enabled
        let symbol = active ? "computermouse.fill" : "computermouse"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "ScrollFix") {
            img.isTemplate = true
            statusItem.button?.image = img
        } else {
            statusItem.button?.title = "SF"
        }
        statusItem.button?.appearsDisabled = !active

        if !running {
            statusLine.title = "⚠︎ Needs Accessibility permission"
        } else {
            statusLine.title = engine.enabled ? "ScrollFix is active" : "ScrollFix is paused"
        }
        statsLine.title = "Glitches blocked this session: \(engine.filter.blocked)"
        permissionItem.isHidden = running
        enabledItem.state = engine.enabled ? .on : .off

        let mosRunning = mos != nil
        mosLine.isHidden = !mosRunning
        quitMosItem.isHidden = !mosRunning
        smoothItem.state = defaults.bool(forKey: Keys.smooth) ? .on : .off
        if let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier {
            appItem.isHidden = false
            appItem.title = "Smooth in \(front.localizedName ?? id)"
            appItem.state = rawApps.contains(id) ? .off : .on
        } else {
            appItem.isHidden = true
        }

        for (items, key) in [(strengthItems, Keys.strength), (notchItems, Keys.notch), (glideItems, Keys.glide)] {
            for item in items {
                item.state = (item.representedObject as? String) == defaults.string(forKey: key) ? .on : .off
            }
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func menuWillOpen(_ menu: NSMenu) { refreshUI() }

    // MARK: Permission handling

    func tryStart(prompt: Bool) {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        if trusted && engine.start() {
            permissionTimer?.invalidate()
            permissionTimer = nil
        } else if permissionTimer == nil {
            // Keep checking until the user flips the switch in System Settings.
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                guard let self else { return }
                if AXIsProcessTrusted() && self.engine.start() {
                    self.permissionTimer?.invalidate()
                    self.permissionTimer = nil
                    self.refreshUI()
                }
            }
        }
        refreshUI()
    }

    @objc func openAccessibility() {
        tryStart(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func restart() {
        tryStart(prompt: false)
    }

    // MARK: Actions

    @objc func toggleEnabled() {
        engine.enabled.toggle()
        defaults.set(engine.enabled, forKey: Keys.enabled)
        refreshUI()
    }

    @objc func pickStrength(_ sender: NSMenuItem) { pick(sender, Keys.strength) }
    @objc func pickNotch(_ sender: NSMenuItem) { pick(sender, Keys.notch) }
    @objc func pickGlide(_ sender: NSMenuItem) { pick(sender, Keys.glide) }

    func pick(_ sender: NSMenuItem, _ key: String) {
        defaults.set(sender.representedObject as? String, forKey: key)
        loadPresets()
        refreshUI()
    }

    @objc func toggleSmooth() {
        defaults.set(!defaults.bool(forKey: Keys.smooth), forKey: Keys.smooth)
        updateSmoothing()
        refreshUI()
    }

    @objc func toggleApp() {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        let apps = rawApps
        defaults.set(apps.contains(id) ? apps.filter { $0 != id } : apps + [id], forKey: Keys.rawApps)
        updateSmoothing()
        refreshUI()
    }

    @objc func quitMos() {
        mos?.terminate()   // our smoothing switches on once it's gone, see runningApps
    }

    @objc func copyLog() {
        let header = "ScrollFix log, strength \(engine.filter.strength.name), blocked \(engine.filter.blocked)\ngap\tdirection\tpoints\tresult\n"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(header + engine.log.joined(separator: "\n"), forType: .string)
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        refreshUI()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
