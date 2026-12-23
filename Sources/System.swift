// Everything that talks to macOS: power assertions, the lid, battery, CPU and processes.

import AppKit
import IOKit.ps
import IOKit.pwr_mgt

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
                                           "Caffeine is keeping this Mac awake" as CFString, &new) == kIOReturnSuccess {
                id = new
            }
        } else if !on, id != 0 {
            IOPMAssertionRelease(id)
            id = 0
        }
    }
}

// MARK: - Lid sleep

/// Idle assertions never stop lid sleep: the kernel decides that in `IOPMrootDomain::shouldSleepOnClamshellClosed()`.
///
/// `hold` sets the kernel's "ignore the lid" flag (`kPMSetClamshellSleepState`), which needs no password. macOS's
/// own power service writes the same flag, so it has to be set again regularly and may lose a race. For those Macs
/// there is `startGuard`, which holds `pmset disablesleep` from a small root script. See `lidGuardScript`.
enum Lid {
    private static let setClamshellSleepState: UInt32 = 12   // kPMSetClamshellSleepState in IOPMLibDefs.h

    /// nil on Macs without a lid.
    static var isClosed: Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }

    /// Clearing the flag with the lid shut makes the kernel sleep the Mac at once, unless an external display is in use.
    @discardableResult
    static func hold(_ on: Bool) -> Bool {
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

/// A number is a PID. Anything else is matched against running command lines.
func processIsRunning(_ query: String) async -> Bool {
    if let pid = Int32(query) { return pid > 0 && (kill(pid, 0) == 0 || errno == EPERM) }
    let own = getpid()
    return await run("/bin/ps", ["-axo", "pid=,args="]).output.split(separator: "\n").contains { line in
        let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, let pid = Int32(parts[0]), pid != own else { return false }
        return commandLine(String(parts[1]), matches: query)
    }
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
