import AppKit
import CoreGraphics
import Darwin
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

let supportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("WAKEY", isDirectory: true)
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
    guard fd >= 0 else { throw NSError(domain: "WAKEY journal", code: Int(errno)) }
    defer { close(fd); try? FileManager.default.removeItem(at: temporary) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    try handle.write(contentsOf: data)
    guard fsync(fd) == 0, rename(temporary.path, journalURL.path) == 0 else {
        throw NSError(domain: "WAKEY journal", code: Int(errno))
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
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "WAKEY Stay Awake" as CFString, &idle) == kIOReturnSuccess else { return false }
        }
        if requestedDisplay && display == 0 {
            guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "WAKEY Stay Awake display" as CFString, &display) == kIOReturnSuccess else { return false }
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
        } else {
            notice = ""
            enabled = true
            displayPolicy.reset()
            tick()
        }
        onChange?()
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
        active = false
        _ = assertions.update(idle: false, display: false)
        if journal.owned { _ = restoreOwnership() }
    }

    private func stop(reason: String?) {
        enabled = false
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
        let quit = NSMenuItem(title: "Quit WAKEY", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(toggleItem)
        menu.addItem(.separator())
        menu.addItem(quit)
        statusItem.menu = menu
        refresh()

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

    func menuWillOpen(_ menu: NSMenu) {
        refresh()
    }

    private func refresh() {
        let text: String
        if !controller.supported {
            text = "WAKEY isn't supported on this Mac"
        } else if controller.enabled && controller.active {
            text = "Keeping this Mac awake"
        } else if !controller.notice.isEmpty {
            text = reasonText[controller.notice] ?? "WAKEY is off"
        } else {
            text = "WAKEY is off"
        }
        statusLine.title = text
        toggleItem.state = controller.enabled ? .on : .off
        toggleItem.isEnabled = controller.supported

        let on = controller.enabled && controller.active
        let symbol = controller.notice == "recovery_failed"
            ? "exclamationmark.triangle.fill"
            : (on ? "cup.and.saucer.fill" : "cup.and.saucer")
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "WAKEY")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = text
    }
}

guard (try? prepareSupportDirectory()) != nil else {
    fputs("WAKEY: couldn't create its support directory.\n", stderr)
    exit(1)
}
let instanceLock = acquireInstanceLock()
guard instanceLock >= 0 else {
    fputs("WAKEY is already running.\n", stderr)
    exit(1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
