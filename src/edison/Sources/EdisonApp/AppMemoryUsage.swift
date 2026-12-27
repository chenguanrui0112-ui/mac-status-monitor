import AppKit
import Darwin

struct AppMemoryUsage: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    private(set) var bytes: UInt64 = 0
    // Keep the sampled instances. A path or PID could refer to a relaunched app by confirmation time.
    private(set) var instances: [NSRunningApplication] = []

    struct ProcessSample {
        let pid: pid_t
        let parent: pid_t
        let app: String?
        let bytes: UInt64
    }

    static func isUserApp(_ url: URL, policy: NSApplication.ActivationPolicy) -> Bool {
        let path = url.path
        guard url.pathExtension.lowercased() == "app", !path.contains(".app/Contents/"),
              !path.hasPrefix("/System/Library/"), !path.hasPrefix("/usr/") else { return false }
        // Include standard macOS apps (including Safari on Cryptex) and standalone menu bar apps.
        return policy == .regular || (policy == .accessory && !path.hasPrefix("/System/"))
    }

    private static func currentUserInfo(_ pid: pid_t) -> proc_bsdshortinfo? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard pid > 0, proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size,
              info.pbsi_uid == geteuid() else { return nil }
        return info
    }

    static func snapshot() async -> [Self] {
        var apps: [String: Self] = [:]
        var mainProcesses: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard !app.isTerminated, let url = app.bundleURL, isUserApp(url, policy: app.activationPolicy),
                  currentUserInfo(pid) != nil else { continue }
            let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
            apps[url.path, default: Self(id: url.path, name: name)].instances.append(app)
            mainProcesses[pid] = url.path
        }

        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimatedCount) + 128)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return [] }
        var samples: [ProcessSample] = []
        var path = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(count)) where pid > 0 {
            if Task.isCancelled { return [] }
            guard let info = currentUserInfo(pid) else { continue }
            var owner = mainProcesses[pid]
            if owner == nil, proc_pidpath(pid, &path, UInt32(path.count)) > 0 {
                let executable = String(cString: path)
                if let suffix = executable.range(of: ".app/") {
                    let bundle = String(executable[..<suffix.lowerBound]) + ".app"
                    if apps[bundle] != nil { owner = bundle }
                }
            }
            var usage = rusage_info_v2()
            let result = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            samples.append(ProcessSample(pid: pid, parent: pid_t(info.pbsi_ppid), app: owner,
                                         bytes: result == 0 ? usage.ri_phys_footprint : 0))
        }
        return ranked(samples, apps: apps)
    }

    static func ranked(_ samples: [ProcessSample], apps: [String: Self]) -> [Self] {
        let processes = Dictionary(samples.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var totals = apps
        for sample in processes.values where sample.bytes > 0 {
            var current: ProcessSample? = sample
            var visited = Set<pid_t>()
            while let process = current, visited.insert(process.pid).inserted {
                if let app = process.app {
                    totals[app]?.bytes += sample.bytes
                    break
                }
                current = processes[process.parent]
            }
        }
        return totals.values.sorted {
            $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes
        }
    }

    var canForceQuit: Bool {
        !instances.isEmpty && !instances.contains(.current)
    }

    func requestForceQuit() -> Bool {
        guard canForceQuit else { return false }
        let running = instances.filter { !$0.isTerminated }
        guard running.allSatisfy({ app in
            let pid = app.processIdentifier
            guard let url = app.bundleURL, url.path == id, Self.isUserApp(url, policy: app.activationPolicy),
                  Self.currentUserInfo(pid) != nil else { return false }
            return NSRunningApplication(processIdentifier: pid) == app
        }) else { return false }

        var accepted = true
        for app in running where !app.forceTerminate() && !app.isTerminated {
            accepted = false
        }
        return accepted
    }
}
