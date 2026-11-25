// ScrollFix — filters spurious reverse-direction ticks from cheap mouse scroll wheels.
//
// How it works:
//   A CGEventTap at the HID level (before Mos or any app sees the event) watches
//   discrete mouse-wheel events. If a tick arrives in the OPPOSITE direction of the
//   last accepted tick, and it comes within a short time window, it is treated as a
//   glitch and dropped. A real direction change still gets through: either you pause
//   longer than the window, or you keep scrolling the new way for a few ticks.
//
//   Trackpads / Magic Mouse (continuous scroll events) are never touched.

import Cocoa
import ApplicationServices
import ServiceManagement

// MARK: - Settings

struct Strength {
    let name: String
    let windowMs: UInt64   // opposite ticks within this time of the last good tick are suspicious
    let confirm: Int       // this many consecutive opposite ticks = a real direction change
}

let strengths: [Strength] = [
    Strength(name: "Light",   windowMs: 150, confirm: 2),
    Strength(name: "Normal",  windowMs: 250, confirm: 3),
    Strength(name: "Strong",  windowMs: 400, confirm: 4),
    Strength(name: "Maximum", windowMs: 650, confirm: 6),
]

enum Keys {
    static let enabled = "enabled"
    static let strength = "strength"
}

// MARK: - Filter

final class ScrollFilter {
    var enabled = true
    var strength = strengths[1]
    private(set) var blocked = 0
    private(set) var passed = 0

    private var tap: CFMachPort?
    private var lastDir = 0
    private var lastAccepted: UInt64 = 0
    private var pendingOpposite = 0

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
                let me = Unmanaged<ScrollFilter>.fromOpaque(refcon!).takeUnretainedValue()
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

        // Only physical notched wheels; leave trackpads / Magic Mouse / synthetic smooth scroll alone.
        if event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 { return pass }

        var delta = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        if delta == 0 { delta = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) }
        if delta == 0 {
            let fixed = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
            delta = fixed > 0 ? 1 : (fixed < 0 ? -1 : 0)
        }
        if delta == 0 { return pass }   // horizontal-only event (tilt wheel) — not our business

        let dir = delta > 0 ? 1 : -1
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let windowNs = strength.windowMs * 1_000_000

        let sameDir = (lastDir == 0 || dir == lastDir)
        let stale = now &- lastAccepted > windowNs

        if sameDir || stale {
            accept(dir: dir, now: now)
            return pass
        }

        // Opposite direction, right in the middle of scrolling: suspicious.
        pendingOpposite += 1
        if pendingOpposite >= strength.confirm {
            accept(dir: dir, now: now)   // user really reversed direction
            return pass
        }
        blocked += 1
        return nil   // drop the glitch
    }

    private func accept(dir: Int, now: UInt64) {
        lastDir = dir
        lastAccepted = now
        pendingOpposite = 0
        passed += 1
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let filter = ScrollFilter()
    let defaults = UserDefaults.standard
    var statusItem: NSStatusItem!
    var permissionTimer: Timer?

    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let statsLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let enabledItem = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "e")
    let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    let permissionItem = NSMenuItem(title: "Grant Accessibility Permission…", action: #selector(openAccessibility), keyEquivalent: "")
    var strengthItems: [NSMenuItem] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [Keys.enabled: true, Keys.strength: "Normal"])
        filter.enabled = defaults.bool(forKey: Keys.enabled)
        let saved = defaults.string(forKey: Keys.strength) ?? "Normal"
        filter.strength = strengths.first { $0.name == saved } ?? strengths[1]

        buildMenu()
        tryStart(prompt: true)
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
        menu.addItem(.separator())

        enabledItem.target = self
        menu.addItem(enabledItem)

        let strengthMenu = NSMenu()
        for s in strengths {
            let item = NSMenuItem(title: "\(s.name)  (\(s.windowMs) ms)", action: #selector(pickStrength(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = s.name
            strengthMenu.addItem(item)
            strengthItems.append(item)
        }
        let strengthParent = NSMenuItem(title: "Filter Strength", action: nil, keyEquivalent: "")
        strengthParent.submenu = strengthMenu
        menu.addItem(strengthParent)

        loginItem.target = self
        menu.addItem(loginItem)
        permissionItem.target = self

        menu.addItem(.separator())
        let reset = NSMenuItem(title: "Restart Filter", action: #selector(restart), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        menu.addItem(NSMenuItem(title: "Quit ScrollFix", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
        refreshUI()
    }

    func refreshUI() {
        let running = filter.isRunning
        let active = running && filter.enabled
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
            statusLine.title = filter.enabled ? "ScrollFix is active" : "ScrollFix is paused"
        }
        statsLine.title = "Glitches blocked this session: \(filter.blocked)"
        permissionItem.isHidden = running
        enabledItem.state = filter.enabled ? .on : .off
        for item in strengthItems {
            item.state = (item.representedObject as? String) == filter.strength.name ? .on : .off
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func menuWillOpen(_ menu: NSMenu) { refreshUI() }

    // MARK: Permission handling

    func tryStart(prompt: Bool) {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        if trusted && filter.start() {
            permissionTimer?.invalidate()
            permissionTimer = nil
        } else if permissionTimer == nil {
            // Keep checking until the user flips the switch in System Settings.
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                guard let self else { return }
                if AXIsProcessTrusted() && self.filter.start() {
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
        filter.enabled.toggle()
        defaults.set(filter.enabled, forKey: Keys.enabled)
        refreshUI()
    }

    @objc func pickStrength(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let s = strengths.first(where: { $0.name == name }) else { return }
        filter.strength = s
        defaults.set(name, forKey: Keys.strength)
        refreshUI()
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
