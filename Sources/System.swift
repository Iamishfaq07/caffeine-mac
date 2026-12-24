// Everything that talks to macOS: power assertions, the lid, battery, CPU and processes.

import AppKit
import IOKit.ps
import IOKit.pwr_mgt

// MARK: - Edition

/// The App Store edition (`-D STORE`, see Store/build.sh) runs in Apple's sandbox, so it has no lid-closed mode,
/// can't see other processes, and doesn't put the Mac or its screen to sleep.
enum Edition {
    #if STORE
    static let isStore = true
    #else
    static let isStore = false
    #endif
}

let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    ?? (Edition.isStore ? "Caffeine Cup" : "Caffeine")

// MARK: - Idle sleep

/// One IOKit power assertion, the mechanism `caffeinate` uses.
final class PowerAssertion {
    private let type: String
    private var id: IOPMAssertionID = 0

    init(_ type: String) { self.type = type }

    func set(_ on: Bool) {
        if on, id == 0 {
            var new: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           "\(appName) is keeping this Mac awake" as CFString, &new) == kIOReturnSuccess {
                id = new
            }
        } else if !on, id != 0 {
            IOPMAssertionRelease(id)
            id = 0
        }
    }
}

// MARK: - Lid sleep

#if STORE
/// Acts like a Mac without a lid.
enum Lid {
    static var rehearsing = false
    static let isClosed: Bool? = nil
    static let isDocked = false
    static func recheck() {}
    static func startSitter() -> Process? { nil }
    @discardableResult static func hold(_ on: Bool) -> Bool { false }
    static func setGuardFlag(_ on: Bool) {}
    static func startGuard() async -> Bool { false }
    static func sleepDisabledSystemWide() async -> Bool { false }
    static func restoreSystemSleep() async -> Bool { false }
}
#else
/// Idle assertions never stop lid sleep: the kernel decides that in `IOPMrootDomain::shouldSleepOnClamshellClosed()`.
///
/// `hold` sets the kernel's "ignore the lid" flag (`kPMSetClamshellSleepState`), which needs no password. macOS's
/// own power service writes the same flag, so it has to be set again regularly and may lose a race. For those Macs
/// there is `startGuard`, which holds `pmset disablesleep` from a small root script. See `lidGuardScript`.
enum Lid {
    private static let setClamshellSleepState: UInt32 = 12   // kPMSetClamshellSleepState in IOPMLibDefs.h

    /// Set by the tools in Tools/, which show the real panel but must leave this Mac's lid alone.
    static var rehearsing = false

    /// nil on Macs without a lid.
    static var isClosed: Bool? {
        if rehearsing { return false }
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    /// True while a shut MacBook is running a desk setup. There, macOS itself relies on the same kernel flag,
    /// so clearing it would put a docked Mac to sleep.
    static var isDocked: Bool { Machine.onAC && Machine.hasExternalDisplay }

    /// Makes the kernel look at the lid again, and sleep if it's shut.
    static func recheck() {
        guard !isDocked else { return }
        hold(true)
        hold(false)
    }

    /// The kernel keeps the flag after Caffeine is gone, so a second copy of the app waits for this one to
    /// end, however it ends, and then clears the flag. See `sitUntilExit`.
    static func startSitter() -> Process? {
        // Only the app understands `sitterArgument`; Tools/Snapshot.swift shares this code but has no bundle.
        guard Bundle.main.bundleIdentifier != nil, let app = Bundle.main.executableURL else { return nil }
        let process = Process()
        process.executableURL = app
        process.arguments = [sitterArgument, String(getpid())]
        do { try process.run() } catch { return nil }
        return process
    }

    static let sitterArgument = "--release-lid-after"

    static func sitUntilExit(of pid: pid_t) -> Never {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        func finish() {
            // Give the root script time to let go first. A new copy of Caffeine looks after the flag itself.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                let id = Bundle.main.bundleIdentifier ?? ""
                let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != getpid() }
                if others.isEmpty { recheck() }
                exit(0)
            }
        }
        source.setEventHandler(handler: finish)
        source.resume()
        if kill(pid, 0) != 0, errno == ESRCH { finish() }
        dispatchMain()
    }

    /// Clearing the flag with the lid shut makes the kernel sleep the Mac at once, unless an external display is in use.
    @discardableResult
    static func hold(_ on: Bool) -> Bool {
        if rehearsing { return true }
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else { return false }
        defer { IOServiceClose(port) }
        var input: UInt64 = on ? 1 : 0
        return IOConnectCallScalarMethod(port, setClamshellSleepState, &input, 1, nil, nil) == kIOReturnSuccess
    }

    // The root script holds sleep off only while this file exists.
    private static var flagURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Caffeine/lid-guard")
    }

    static func setGuardFlag(_ on: Bool) {
        if on {
            try? FileManager.default.createDirectory(at: flagURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: flagURL.path, contents: nil)
        } else {
            try? FileManager.default.removeItem(at: flagURL)
        }
    }

    static func startGuard() async -> Bool {
        let script = lidGuardScript(pid: getpid(), flagPath: flagURL.path)
        return await runAsAdmin("/bin/sh -c \(shellQuoted(script)) >/dev/null 2>&1 &",
                                prompt: "Caffeine will keep your Mac awake with the lid closed until it is turned off or quits.")
    }

    static func sleepDisabledSystemWide() async -> Bool {
        sleepIsDisabled(pmsetOutput: await run("/usr/bin/pmset", ["-g"]).output)
    }

    static func restoreSystemSleep() async -> Bool {
        await runAsAdmin("/usr/bin/pmset -a disablesleep 0", prompt: "Caffeine will let your Mac sleep normally again.")
    }

    private static func runAsAdmin(_ command: String, prompt: String) async -> Bool {
        await run("/usr/bin/osascript", ["-e", adminAppleScript(command, prompt: prompt)]).status == 0
    }
}

#endif

// MARK: - Power, heat, displays

struct Battery: Equatable { var percent: Int; var charging: Bool }

enum Machine {
    static var onAC: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return true }
        return type as String == kIOPMACPowerKey
    }

    static var battery: Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let full = details[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            return Battery(percent: current * 100 / full, charging: details[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }

    static var heat: Heat {
        switch ProcessInfo.processInfo.thermalState {
        case .critical: return .critical
        case .serious: return .serious
        default: return .normal
        }
    }

    static var hasExternalDisplay: Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }

    /// True when the app was opened inside its disk image, or from a download that macOS runs from a hidden copy.
    /// Either one goes away, and "Open at login" with it.
    static var runsFromDownload: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    static var secondsSinceInput: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    static func sleepNow() {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else { return }
        IOPMSleepSystem(port)
        IOServiceClose(port)
    }

    static func screenOff() {
        Task { _ = await run("/usr/bin/pmset", ["displaysleepnow"]) }
    }
}

/// Two copies would fight over the lid flag, so the one opened last (often an update) replaces the others.
func quitOtherCopies() {
    guard let id = Bundle.main.bundleIdentifier else { return }
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != getpid() }
    others.forEach { $0.terminate() }
    // Let them put normal sleep back before this copy takes over.
    let deadline = Date() + 3
    while Date() < deadline, others.contains(where: { kill($0.processIdentifier, 0) == 0 }) { usleep(50_000) }
}

/// Measures how many cores' worth of CPU has been in use since the last call.
struct CPUSampler {
    private var last: (busy: UInt64, total: UInt64)?

    mutating func coresInUse() -> Double {
        var load = host_cpu_load_info()
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let (user, system, idle, nice) = load.cpu_ticks
        let busy = UInt64(user) + UInt64(system) + UInt64(nice)
        let now = (busy: busy, total: busy + UInt64(idle))
        defer { last = now }
        guard let last = last, now.total > last.total, now.busy >= last.busy else { return 0 }
        return Double(now.busy - last.busy) / Double(now.total - last.total) * Double(ProcessInfo.processInfo.activeProcessorCount)
    }
}

// MARK: - Processes

/// A number is a PID. Anything else is matched against running command lines. nil means we couldn't look.
func processIsRunning(_ query: String) async -> Bool? {
    if let pid = Int32(query) { return pid > 0 && (kill(pid, 0) == 0 || errno == EPERM) }
    let list = await run("/bin/ps", ["-axo", "pid=,ppid=,args="])
    guard list.status == 0, !list.output.isEmpty else { return nil }
    return processList(list.output, shows: query, ignoring: getpid())
}

/// Everything hard at work right now, busiest first. nil means we couldn't look.
func currentJobs() async -> [Job]? {
    let list = await run("/bin/ps", ["-axo", "pid=,ppid=,pcpu=,args="])
    guard list.status == 0, !list.output.isEmpty else { return nil }
    return runningJobs(list.output, ignoring: getpid())
}

/// Other programs that keep this Mac from sleeping right now.
func othersKeepingAwake() -> [String] {
    var found: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsByProcess(&found) == kIOReturnSuccess,
          let all = found?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
    let kinds = [kIOPMAssertionTypePreventUserIdleSystemSleep, kIOPMAssertionTypePreventSystemSleep, kIOPMAssertionTypePreventUserIdleDisplaySleep,
                 kIOPMAssertionTypeNoIdleSleep, kIOPMAssertionTypeNoDisplaySleep]
    var names = Set<String>()
    for (pid, held) in all where pid.int32Value != getpid() {
        guard let holding = held.first(where: { kinds.contains($0[kIOPMAssertionTypeKey] as? String ?? "") && ($0[kIOPMAssertionLevelKey] as? Int ?? 0) > 0 }) else { continue }
        let name = holding["Process Name"] as? String ?? ""
        if let app = NSRunningApplication(processIdentifier: pid.int32Value), app.activationPolicy != .prohibited {
            names.insert(app.localizedName ?? name)
        } else if name == "coreaudiod" {
            names.insert("something playing sound")
        } else if !name.isEmpty, name == "caffeinate" || !name.hasSuffix("d") {
            names.insert(name)          // the rest are macOS's own daemons, which hold on for a moment while someone uses the Mac
        }
    }
    return names.sorted()
}

#if STORE
/// The sandbox hides the history.
func sleepHistory() async -> [SleepSpan]? { nil }
#else
/// When the Mac slept lately, from macOS's own log. nil means we couldn't look.
func sleepHistory() async -> [SleepSpan]? {
    let log = await run("/bin/sh", ["-c", "/usr/bin/pmset -g log | /usr/bin/grep -E '^[0-9: +-]+ (Sleep|Wake|Start) +\t'"])
    guard log.status == 0, !log.output.isEmpty else { return nil }
    return sleepSpans(log.output)
}
#endif

/// Every app on this Mac that a person might name.
@MainActor
func knownApps() -> [KnownApp] {
    var apps: [String: KnownApp] = [:]
    let files = FileManager.default
    let user = files.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
    for folder in ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", user] {
        for item in (try? files.contentsOfDirectory(atPath: folder)) ?? [] where item.hasSuffix(".app") {
            guard let id = Bundle(path: folder + "/" + item)?.bundleIdentifier else { continue }
            apps[id] = KnownApp(id: id, name: String(item.dropLast(4)), running: false)
        }
    }
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
        if let id = app.bundleIdentifier { apps[id] = KnownApp(id: id, name: app.localizedName ?? id, running: true) }
    }
    if let own = Bundle.main.bundleIdentifier { apps[own] = nil }
    return apps.values.sorted { $0.id < $1.id }
}

/// Runs a tool off the main thread and returns what it printed.
func run(_ path: String, _ arguments: [String]) async -> (status: Int32, output: String) {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch {
                continuation.resume(returning: (-1, ""))
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
        }
    }
}
