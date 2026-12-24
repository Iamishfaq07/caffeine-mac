// Prints whether a process ignores SIGTERM. macOS's `ps` can't show this. Used by the Build workflow.
//   ignores-term <pid>
//   ignores-term helper     starts a program the way Caffeine does, while ignoring SIGTERM, and looks at that
import Foundation

func ignoresTerm(_ pid: pid_t) -> Bool {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else {
        fatalError("no process \(pid)")
    }
    return info.kp_proc.p_sigignore & (1 << UInt32(SIGTERM - 1)) != 0
}

if CommandLine.arguments[1] == "helper" {
    signal(SIGTERM, SIG_IGN)
    let helper = Process()
    helper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    helper.arguments = ["30"]
    try! helper.run()
    usleep(300_000)
    print(ignoresTerm(helper.processIdentifier))
    kill(helper.processIdentifier, SIGKILL)
} else {
    print(ignoresTerm(pid_t(CommandLine.arguments[1])!))
}
