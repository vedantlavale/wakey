import AppKit
import CoreGraphics
import Darwin
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

let supportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("wakey", isDirectory: true)
let journalURL = supportDirectory.appendingPathComponent("journal.json")
let lockURL = supportDirectory.appendingPathComponent("lock")

func prepareSupportDirectory() throws {
    try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDirectory.path)
}

func acquireInstanceLock() -> Int32 {
    let fd = open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { return -1 }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return -1 }
    return fd
}

func readJournal() -> WakeJournal? {
    let fd = open(journalURL.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    let data = FileHandle(fileDescriptor: fd, closeOnDealloc: false).readDataToEndOfFile()
    return try? JSONDecoder().decode(WakeJournal.self, from: data)
}

func writeJournal(_ journal: WakeJournal) throws {
    let data = try JSONEncoder().encode(journal)
    let temporary = supportDirectory.appendingPathComponent(UUID().uuidString)
    let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw NSError(domain: "wakey journal", code: Int(errno)) }
    defer { close(fd); try? FileManager.default.removeItem(at: temporary) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    try handle.write(contentsOf: data)
    guard fsync(fd) == 0, rename(temporary.path, journalURL.path) == 0 else {
        throw NSError(domain: "wakey journal", code: Int(errno))
    }
    let parent = open(supportDirectory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    if parent >= 0 { _ = fsync(parent); close(parent) }
}

func rootProperty(_ key: String) -> Bool? {
    let service = IOServiceGetMatchingService(mach_port_t(0), IOServiceMatching("IOPMrootDomain"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
}

// Global kernel clamshell control, NOT a process-owned assertion: it survives
// this process dying, so ownership is journaled before the call.
func setLidSleepDisabled(_ disabled: Bool) -> Bool {
    let service = IOServiceGetMatchingService(mach_port_t(0), IOServiceMatching("IOPMrootDomain"))
    guard service != 0 else { return false }
    defer { IOObjectRelease(service) }
    var connection: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return false }
    defer { IOServiceClose(connection) }
    var input: UInt64 = disabled ? 1 : 0
    // kPMSetClamshellSleepState, from the SDK's IOPMLibDefs.h.
    return IOConnectCallScalarMethod(connection, 12, &input, 1, nil, nil) == KERN_SUCCESS
}

func power() -> (Bool?, Int?) {
    guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, nil) }
    for source in sources {
        guard let info = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
              info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let state = info[kIOPSPowerSourceStateKey] as? String else { continue }
        let current = info[kIOPSCurrentCapacityKey] as? Int
        let maximum = info[kIOPSMaxCapacityKey] as? Int
        let percent = current.flatMap { current in maximum.flatMap { $0 > 0 ? current * 100 / $0 : nil } }
        return (state == kIOPSBatteryPowerValue, percent)
    }
    return (false, nil)
}

func docked() -> Bool? {
    let (battery, _) = power()
    guard let battery else { return nil }
    if battery { return false }
    var displays = [CGDirectDisplayID](repeating: 0, count: 32)
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return nil }
    return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
}

func displaySleep() -> Bool {
    let command = Process()
    command.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    command.arguments = ["displaysleepnow"]
    command.standardOutput = FileHandle.nullDevice
    command.standardError = FileHandle.nullDevice
    do { try command.run() } catch { return false }
    let until = ProcessInfo.processInfo.systemUptime + 2
    while command.isRunning && ProcessInfo.processInfo.systemUptime < until { usleep(10_000) }
    if command.isRunning { kill(command.processIdentifier, SIGKILL) }
    command.waitUntilExit()
    return command.terminationStatus == 0
}

// Process-owned IOPM assertions are released automatically if this app dies.
struct WakeAssertions {
    var idle: IOPMAssertionID = 0
    var display: IOPMAssertionID = 0

    mutating func update(idle requestedIdle: Bool, display requestedDisplay: Bool) -> Bool {
        if !requestedDisplay && display != 0 { IOPMAssertionRelease(display); display = 0 }
        if !requestedIdle && idle != 0 { IOPMAssertionRelease(idle); idle = 0 }
        if requestedIdle && idle == 0 {
            guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "wakey Stay Awake" as CFString, &idle) == kIOReturnSuccess else { return false }
        }
        if requestedDisplay && display == 0 {
            guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "wakey Stay Awake display" as CFString, &display) == kIOReturnSuccess else { return false }
        }
        return true
    }
}

final class WakeController {
    var onChange: (() -> Void)?

    private(set) var enabled = false
    private(set) var active = false
    private(set) var notice = ""
    let supported: Bool

    var remainingSeconds: TimeInterval? {
        guard enabled, let deadlineUptime else { return nil }
        return max(0, deadlineUptime - ProcessInfo.processInfo.systemUptime)
    }

    private var deadlineUptime: TimeInterval?
    private var journal = WakeJournal()
    private var assertions = WakeAssertions()
    private var displayPolicy = WakeDisplayPolicy()

    init() {
        #if arch(arm64)
        let platformSupported = WakeSupport.supportsOS(
            majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        #else
        let platformSupported = false
        #endif
        supported = platformSupported && rootProperty("AppleClamshellState") != nil && power().0 != nil
        recoverOnLaunch()
    }

    func toggle() {
        guard supported else { return }
        if enabled {
            stop(reason: nil)
            onChange?()
        } else {
            turnOn(deadlineUptime: nil)
        }
    }

    func startTimed(minutes: Int) {
        guard supported, minutes > 0 else { return }
        turnOn(deadlineUptime: ProcessInfo.processInfo.systemUptime + TimeInterval(minutes) * 60)
    }

    private func turnOn(deadlineUptime: TimeInterval?) {
        notice = ""
        self.deadlineUptime = deadlineUptime
        enabled = true
        displayPolicy.reset()
        tick()
    }

    func tick() {
        defer { onChange?() }
        guard supported else { return }
        if !enabled {
            active = false
            _ = assertions.update(idle: false, display: false)
            if journal.owned {
                if restoreOwnership() {
                    if notice == "recovery_failed" { notice = "" }
                } else {
                    notice = "recovery_failed"
                }
            }
            return
        }

        if let deadlineUptime, ProcessInfo.processInfo.systemUptime >= deadlineUptime {
            stop(reason: "timer_ended")
            return
        }

        let (onBattery, percent) = power()
        if let reason = WakeSafety.stopReason(
            thermalCritical: ProcessInfo.processInfo.thermalState == .critical,
            onBattery: onBattery, percent: percent) {
            stop(reason: reason)
            return
        }

        let lidClosed = rootProperty("AppleClamshellState") == true
        guard assertions.update(idle: true, display: !lidClosed) else {
            _ = assertions.update(idle: false, display: false)
            stop(reason: "native_failed")
            return
        }
        guard rootProperty("AppleClamshellState") != nil else {
            stop(reason: "unsupported")
            return
        }

        if !journal.owned {
            journal.owned = true
            do {
                try writeJournal(journal)
            } catch {
                journal.owned = false
                stop(reason: "recovery_failed")
                return
            }
        }
        guard setLidSleepDisabled(true) else {
            stop(reason: "native_failed")
            return
        }

        let closedUndocked = lidClosed && docked() != true
        if displayPolicy.needsSleep(closedUndocked: closedUndocked) && !displaySleep() {
            stop(reason: "display_failed")
            return
        }
        active = true
    }

    func shutdown() {
        enabled = false
        deadlineUptime = nil
        active = false
        _ = assertions.update(idle: false, display: false)
        if journal.owned { _ = restoreOwnership() }
    }

    private func stop(reason: String?) {
        enabled = false
        deadlineUptime = nil
        active = false
        _ = assertions.update(idle: false, display: false)
        displayPolicy.reset()
        if journal.owned && !restoreOwnership() {
            notice = "recovery_failed"
        } else {
            notice = reason ?? ""
        }
    }

    private func restoreOwnership() -> Bool {
        guard journal.owned else { return true }
        guard setLidSleepDisabled(false) else { return false }
        journal.owned = false
        do {
            try writeJournal(journal)
        } catch {
            journal.owned = true
            return false
        }
        return true
    }

    private func recoverOnLaunch() {
        guard supported else { return }
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return }
        if let saved = readJournal() {
            journal = saved
            guard journal.owned else { return }
        } else {
            // Unreadable journal: conservatively restore normal lid sleep.
            journal = WakeJournal(owned: true)
        }
        if !restoreOwnership() { notice = "recovery_failed" }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: WakeController!
    private var statusItem: NSStatusItem!
    private var statusLine: NSMenuItem!
    private var toggleItem: NSMenuItem!
    private var timerItem: NSMenuItem!
    private var timer: Timer?
    private var signalSources: [DispatchSourceSignal] = []

    private let reasonText: [String: String] = [
        "unsupported": "Not supported on this Mac",
        "critical_heat": "Turned off: Mac is too hot",
        "low_battery": "Turned off: Battery is below 10%",
        "battery_unknown": "Turned off: Battery status unavailable",
        "native_failed": "Couldn't disable lid sleep",
        "display_failed": "Turned off: Couldn't sleep the display",
        "recovery_failed": "Couldn't restore sleep settings. Retrying.",
        "timer_ended": "Timer ended",
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = WakeController()
        controller.onChange = { [weak self] in self?.refresh() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        toggleItem = NSMenuItem(title: "Stay Awake", action: #selector(toggle), keyEquivalent: "")
        toggleItem.target = self
        let timerMenu = NSMenu()
        let presets: [(String, Selector)] = [
            ("30 Minutes", #selector(start30Minutes)),
            ("1 Hour", #selector(start1Hour)),
            ("2 Hours", #selector(start2Hours)),
        ]
        for (title, action) in presets {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            timerMenu.addItem(item)
        }
        timerMenu.addItem(.separator())
        let customItem = NSMenuItem(title: "Custom…", action: #selector(startCustom), keyEquivalent: "")
        customItem.target = self
        timerMenu.addItem(customItem)
        timerItem = NSMenuItem(title: "Stay Awake For", action: nil, keyEquivalent: "")
        timerItem.submenu = timerMenu
        let quit = NSMenuItem(title: "Quit wakey", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(toggleItem)
        menu.addItem(timerItem)
        menu.addItem(.separator())
        menu.addItem(quit)
        statusItem.menu = menu
        refresh()
        controller.toggle()

        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.controller.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        controller.shutdown()
    }

    @objc private func toggle() {
        controller.toggle()
    }

    @objc private func start30Minutes() {
        controller.startTimed(minutes: 30)
    }

    @objc private func start1Hour() {
        controller.startTimed(minutes: 60)
    }

    @objc private func start2Hours() {
        controller.startTimed(minutes: 120)
    }

    @objc private func startCustom() {
        guard let minutes = promptForMinutes() else { return }
        controller.startTimed(minutes: minutes)
    }

    private func promptForMinutes() -> Int? {
        while true {
            let alert = NSAlert()
            alert.messageText = "Stay Awake for How Long?"
            alert.informativeText = "Enter a duration in minutes (1 to 10080)."
            alert.addButton(withTitle: "Start")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
            field.placeholderString = "Minutes"
            field.stringValue = "45"
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let minutes = Int(value), (1...10080).contains(minutes) {
                return minutes
            }
            let problem = NSAlert()
            problem.messageText = "Invalid Duration"
            problem.informativeText = "Enter a whole number of minutes between 1 and 10080."
            problem.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            problem.runModal()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        refresh()
    }

    private func remainingText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return "\(hours)h \(minutes)m left" }
        return "\(minutes)m \(secs)s left"
    }

    private func refresh() {
        let text: String
        if !controller.supported {
            text = "wakey isn't supported on this Mac"
        } else if controller.enabled && controller.active {
            if let remaining = controller.remainingSeconds {
                text = "Keeping this Mac awake: \(remainingText(remaining))"
            } else {
                text = "Keeping this Mac awake"
            }
        } else if !controller.notice.isEmpty {
            text = reasonText[controller.notice] ?? "wakey is off"
        } else {
            text = "wakey is off"
        }
        statusLine.title = text
        toggleItem.state = controller.enabled ? .on : .off
        toggleItem.isEnabled = controller.supported
        timerItem.isEnabled = controller.supported

        let on = controller.enabled && controller.active
        let symbol = controller.notice == "recovery_failed"
            ? "exclamationmark.triangle.fill"
            : (on ? "cup.and.saucer.fill" : "cup.and.saucer")
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "wakey")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = text
    }
}

guard (try? prepareSupportDirectory()) != nil else {
    fputs("wakey: couldn't create its support directory.\n", stderr)
    exit(1)
}
let instanceLock = acquireInstanceLock()
guard instanceLock >= 0 else {
    fputs("wakey is already running.\n", stderr)
    exit(1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
