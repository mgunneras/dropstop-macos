import Cocoa
import SystemConfiguration

// DropStop — a tiny menu bar app to enable/disable the awdl0 interface.
// awdl0 is the Apple Wireless Direct Link interface used by AirDrop/AirPlay.

let app = NSApplication.shared

// MARK: - Shell helpers

/// Runs a command (no elevated privileges) and returns whether it exited 0
/// plus its stdout.
@discardableResult
func run(_ launchPath: String, _ args: [String]) -> (ok: Bool, out: String) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: launchPath)
    proc.arguments = args
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = Pipe()
    do {
        try proc.run()
        proc.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let out = String(data: data, encoding: .utf8) ?? ""
        return (proc.terminationStatus == 0, out)
    } catch {
        return (false, "")
    }
}

/// Wraps a string as a single-quoted shell argument (handles spaces in paths).
func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Escapes a string for embedding inside an AppleScript double-quoted literal.
func appleScriptEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "\\\\")
     .replacingOccurrences(of: "\"", with: "\\\"")
}

/// Runs an AppleScript snippet. Used for the `with administrator privileges`
/// call which triggers the native macOS password dialog.
@discardableResult
func runOsascript(_ source: String) -> Bool {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    proc.arguments = ["-e", source]
    proc.standardOutput = Pipe()
    proc.standardError = Pipe()
    do {
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus == 0
    } catch {
        return false
    }
}

// MARK: - Icon

/// Draws an AirDrop-style icon (concentric broadcast arcs + dot).
/// When `crossed` is true, a diagonal slash is added to signal "disabled".
/// Returned as a template image so it auto-adapts to light/dark menu bars.
func makeIcon(crossed: Bool) -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let img = NSImage(size: size)
    img.lockFocus()

    NSColor.black.setStroke()
    NSColor.black.setFill()

    let center = NSPoint(x: 9, y: 3.5)
    for r in [CGFloat(4), 7, 10] {
        let p = NSBezierPath()
        p.appendArc(withCenter: center, radius: r, startAngle: 55, endAngle: 125)
        p.lineWidth = 1.4
        p.lineCapStyle = .round
        p.stroke()
    }
    let dot = NSBezierPath(ovalIn: NSRect(x: center.x - 1.4, y: center.y - 1.4, width: 2.8, height: 2.8))
    dot.fill()

    if crossed {
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: 3, y: 15))
        slash.line(to: NSPoint(x: 15, y: 3))
        slash.lineWidth = 1.8
        slash.lineCapStyle = .round
        slash.stroke()
    }

    img.unlockFocus()
    img.isTemplate = true
    return img
}

// MARK: - App

class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    let menu = NSMenu()
    var statusRow: NSMenuItem!
    var toggleItem: NSMenuItem!
    var passwordlessItem: NSMenuItem!
    var dynStore: SCDynamicStore?
    var backstopTimer: Timer?
    var lastUp: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self

        statusRow = NSMenuItem(title: "awdl0: …", action: nil, keyEquivalent: "")
        statusRow.isEnabled = false

        toggleItem = NSMenuItem(title: "Toggle awdl0", action: #selector(toggle), keyEquivalent: "")
        toggleItem.target = self

        passwordlessItem = NSMenuItem(title: "Set up passwordless toggling…", action: #selector(enablePasswordless), keyEquivalent: "")
        passwordlessItem.target = self

        let about = NSMenuItem(title: "About DropStop", action: #selector(showAbout), keyEquivalent: "")
        about.target = self

        let quit = NSMenuItem(title: "Quit DropStop", action: #selector(quit), keyEquivalent: "q")
        quit.target = self

        menu.addItem(statusRow)
        menu.addItem(.separator())
        menu.addItem(toggleItem)
        menu.addItem(.separator())
        menu.addItem(passwordlessItem)
        menu.addItem(.separator())
        menu.addItem(about)
        menu.addItem(quit)

        statusItem.menu = menu

        startWatching()
        // Safety-net poll in case a bare flag flip doesn't emit a config event.
        backstopTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    /// Subscribes to SystemConfiguration events for the awdl0 interface so the
    /// icon updates the moment macOS brings it up/down on its own.
    func startWatching() {
        var ctx = SCDynamicStoreContext(version: 0,
                                        info: Unmanaged.passUnretained(self).toOpaque(),
                                        retain: nil, release: nil, copyDescription: nil)
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info = info else { return }
            let me = Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { me.refresh() }
        }
        guard let store = SCDynamicStoreCreate(nil, "com.dropstop.menubar" as CFString, callback, &ctx) else { return }

        // Watch any state key under the awdl0 interface (Link / IPv4 / IPv6 …).
        let patterns = ["State:/Network/Interface/awdl0/.*"] as CFArray
        SCDynamicStoreSetNotificationKeys(store, nil, patterns)

        if let source = SCDynamicStoreCreateRunLoopSource(nil, store, 0) {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        }
        dynStore = store
    }

    /// True if awdl0 currently has the UP flag.
    func isUp() -> Bool {
        let out = run("/sbin/ifconfig", ["awdl0"]).out
        guard let flagsStart = out.range(of: "flags="),
              let lt = out[flagsStart.upperBound...].firstIndex(of: "<"),
              let gt = out[flagsStart.upperBound...].firstIndex(of: ">") else { return false }
        let flags = out[out.index(after: lt)..<gt]
        return flags.contains("UP")
    }

    /// Reads current state off the main thread, then updates the UI.
    func refresh() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let up = self.isUp()
            let passwordless = self.isPasswordlessEnabled()
            DispatchQueue.main.async { self.applyState(up: up, passwordless: passwordless) }
        }
    }

    /// Updates the icon and menu to reflect the given state.
    func applyState(up: Bool, passwordless: Bool) {
        statusRow.title = up ? "awdl0: UP (active)" : "awdl0: DOWN (disabled)"
        toggleItem.title = up ? "Disable awdl0" : "Enable awdl0"
        if up != lastUp {
            statusItem.button?.image = makeIcon(crossed: !up)
            lastUp = up
        }
        if passwordless {
            passwordlessItem.title = "Remove passwordless toggling…"
            passwordlessItem.action = #selector(disablePasswordless)
        } else {
            passwordlessItem.title = "Set up passwordless toggling…"
            passwordlessItem.action = #selector(enablePasswordless)
        }
    }

    @objc func toggle() {
        let direction = isUp() ? "down" : "up"
        // Try the passwordless path first; fall back to the admin prompt.
        let silent = run("/usr/bin/sudo", ["-n", "/sbin/ifconfig", "awdl0", direction])
        if !silent.ok {
            runOsascript("do shell script \"/sbin/ifconfig awdl0 \(direction)\" with administrator privileges")
        }
        refresh()
    }

    // MARK: Passwordless setup

    /// True if the sudoers rule is installed (probed without prompting; the
    /// 0440 root:wheel file isn't readable as the user, so we test capability).
    func isPasswordlessEnabled() -> Bool {
        run("/usr/bin/sudo", ["-n", "-l", "/sbin/ifconfig", "awdl0", "down"]).ok
    }

    /// Absolute path to the bundled setup script.
    func setupScriptPath() -> String? {
        Bundle.main.path(forResource: "dropstop-setup", ofType: "sh")
    }

    /// Runs the setup script as root via a single admin-privileges prompt.
    func runSetup(_ shellArgs: [String]) {
        guard let script = setupScriptPath() else { return }
        let parts = (["/bin/sh", script] + shellArgs).map(shellQuote).joined(separator: " ")
        let apple = "do shell script \"\(appleScriptEscape(parts))\" with administrator privileges"
        runOsascript(apple)
    }

    @objc func enablePasswordless() {
        let user = NSUserName()
        // Only proceed with a safe username; otherwise leave the password path in place.
        guard !user.isEmpty,
              user.range(of: "^[a-zA-Z0-9_-]+$", options: .regularExpression) != nil else { return }
        runSetup(["install", user])
    }

    @objc func disablePasswordless() {
        runSetup(["remove"])
    }

    @objc func showAbout() {
        let alert = NSAlert()
        alert.messageText = "DropStop"
        alert.informativeText = """
        For when awdl0 just won't sit still.

        Made with love in the deep \
        forests of Dalecarlia

        awdl0 down, focus up.

        xMG 🌲
        """
        alert.icon = makeIcon(crossed: true)
        alert.addButton(withTitle: "Tack! 🦌")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }

    // Refresh whenever the menu is opened so the status is always current.
    func menuWillOpen(_ menu: NSMenu) {
        refresh()
    }
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
