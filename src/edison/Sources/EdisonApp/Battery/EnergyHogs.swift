import AppKit

// Like BatteryBar, this estimates energy impact from CPU activity, not measured watts.
struct EnergyHog: Identifiable {
    let id: pid_t
    let name: String
    let icon: NSImage?
    let cpu: Double
}

struct EnergyProcessSample: Sendable, Equatable {
    let pid: pid_t
    let parent: pid_t
    let cpu: Double
    let comm: String
}

@MainActor
final class EnergyHogMonitor: ObservableObject {
    enum State { case loading, ready, unavailable }

    @Published private(set) var state: State = .loading
    @Published private(set) var hogs: [EnergyHog] = []
    private let query: @Sendable () async -> [EnergyProcessSample]?
    private var refreshing = false
    private var lastRefresh: ContinuousClock.Instant?
    private static let interval: Duration = .seconds(10)

    init(query: @escaping @Sendable () async -> [EnergyProcessSample]? = { await readProcesses() }) {
        self.query = query
    }

    // Owned by the detail view's .task. Closing it also cancels a pending ps query.
    func poll() async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: Self.interval) }
            catch { return }
        }
    }

    func refresh() async {
        guard !Task.isCancelled, !refreshing else { return }
        if let lastRefresh, lastRefresh.duration(to: .now) < Self.interval { return }
        refreshing = true
        defer { refreshing = false }
        let samples = await query()
        guard !Task.isCancelled else { return }
        let matches = await Self.identifyApps(samples ?? [])
        guard !Task.isCancelled else { return }
        hogs = matches.map { match in
            let app = match.app
            return EnergyHog(id: app.processIdentifier,
                             name: app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "App",
                             icon: app.icon, cpu: match.cpu)
        }
        state = samples == nil ? .unavailable : .ready
        lastRefresh = .now
    }

    nonisolated static func readProcesses() async -> [EnergyProcessSample]? {
        // Only the current user's executables, never their command-line arguments.
        guard let result = try? await ProcessRunner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/env"),
            arguments: ["LC_ALL=C", "/bin/ps", "-U", String(geteuid()), "-o", "pid=,ppid=,pcpu=,comm="],
            timeout: 2, outputLimit: 4 * 1024 * 1024
        ), result.exitedNormally, result.terminationStatus == 0 else { return nil }
        let samples = parse(String(decoding: result.standardOutput, as: UTF8.self))
        // Even on an idle machine ps lists itself. No valid records means the query failed.
        return samples.isEmpty ? nil : samples
    }

    nonisolated static func parse(_ output: String) -> [EnergyProcessSample] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
            guard fields.count == 4, let pid = pid_t(fields[0]), pid > 0,
                  let parent = pid_t(fields[1]), parent >= 0,
                  let cpu = Double(fields[2]), cpu.isFinite, cpu >= 0 else { return nil }
            return EnergyProcessSample(pid: pid, parent: parent, cpu: cpu, comm: String(fields[3]))
        }
    }

    private struct Match: Sendable {
        let app: NSRunningApplication
        let cpu: Double
    }

    nonisolated private static func identifyApps(_ samples: [EnergyProcessSample]) async -> [Match] {
        guard !samples.isEmpty else { return [] }
        var apps: [pid_t: NSRunningApplication] = [:]
        var paths: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard !app.isTerminated, app != .current, let url = app.bundleURL,
                  AppMemoryUsage.isUserApp(url, policy: app.activationPolicy) else { continue }
            apps[app.processIdentifier] = app
            paths[app.processIdentifier] = url.path
        }
        return ranked(samples, apps: paths).compactMap { row in
            apps[row.pid].map { Match(app: $0, cpu: row.cpu) }
        }
    }

    // Attribute helpers by their outer .app or ancestry, never by partial name matches.
    nonisolated static func ranked(_ samples: [EnergyProcessSample], apps: [pid_t: String])
        -> [(pid: pid_t, cpu: Double)] {
        let processes = Dictionary(samples.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let owners = Dictionary(apps.map { ($0.value, $0.key) }, uniquingKeysWith: min)
        var totals: [pid_t: Double] = [:]
        for sample in processes.values where sample.cpu > 0 {
            var current: EnergyProcessSample? = sample
            var visited = Set<pid_t>()
            while let process = current, visited.insert(process.pid).inserted {
                var path = apps[process.pid]
                if path == nil, let suffix = process.comm.range(of: ".app/") {
                    path = String(process.comm[..<suffix.lowerBound]) + ".app"
                }
                if let path, let owner = owners[path] {
                    totals[owner, default: 0] += sample.cpu
                    break
                }
                current = processes[process.parent]
            }
        }
        return totals.filter { $0.value >= 5 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(3)
            .map { (pid: $0.key, cpu: $0.value) }
    }
}
