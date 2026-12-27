import Foundation

/// Ask Antigravity itself for the signed-in user's Gemini pool. Never read tokens or
/// invoke a model prompt. Menu bar apps don't normally inherit the user's shell PATH.
struct GeminiQuotaProvider: Sendable {
    var home = FileManager.default.homeDirectoryForCurrentUser
    var systemPaths = ["/opt/homebrew/bin/agy", "/usr/local/bin/agy"]

    private var executable: URL? {
        let paths = [".gemini/bin/agy", ".local/bin/agy"].map { home.appendingPathComponent($0) }
            + systemPaths.map { URL(fileURLWithPath: $0) }
        return paths.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    var isInstalled: Bool {
        // Avoid starting a login flow on machines that have never signed in.
        executable != nil && FileManager.default.fileExists(
            atPath: home.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token").path
        )
    }

    func snapshot() async -> AIQuotaSnapshot {
        guard isInstalled, let executable else {
            return AIQuotaSnapshot(message: "请先登录 Antigravity CLI", disconnected: true)
        }
        do {
            let result = try await ProcessRunner.run(
                executableURL: executable, arguments: ["usage", "--json"],
                timeout: 23, outputLimit: 262_144
            )
            guard result.exitedNormally, result.terminationStatus == 0 else {
                return AIQuotaSnapshot(message: "无法读取 Gemini 额度，请检查网络或 Antigravity 登录状态")
            }
            return GeminiQuotaParser.parse(result.standardOutput, at: Date())
        } catch ProcessRunnerError.timedOut {
            return AIQuotaSnapshot(message: "读取 Gemini 额度超时")
        } catch {
            return AIQuotaSnapshot(message: "无法连接 Antigravity CLI")
        }
    }
}

enum GeminiQuotaParser {
    private struct Report: Decodable {
        let status: String
        let command: Command
        struct Command: Decodable {
            let name: String
            let data: Payload
        }
        struct Payload: Decodable { let groups: [Group] }
        struct Group: Decodable {
            let name: String
            let buckets: [Bucket]?
        }
        struct Bucket: Decodable {
            let window: String?
            let remainingFraction: Double?
            let resetTime: String?
        }
    }

    static func parse(_ data: Data, at now: Date) -> AIQuotaSnapshot {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let report = try? decoder.decode(Report.self, from: data),
              report.status == "SUCCESS", report.command.name == "usage" else {
            return AIQuotaSnapshot(message: "无法解析 Gemini 额度")
        }
        // agy also reports Claude/GPT and may return count-only limits. Neither
        // represents a Gemini percentage, even when that pool is completely full.
        guard let group = report.command.data.groups.first(where: {
            ["gemini models", "gemini"].contains($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }) else {
            return AIQuotaSnapshot(message: "当前账号没有 Gemini 额度", disconnected: true)
        }
        var windows: [AIQuotaWindow] = []
        for bucket in group.buckets ?? [] {
            guard let fraction = bucket.remainingFraction, (0...1).contains(fraction) else { continue }
            let duration: Int
            let title: String
            switch bucket.window?.lowercased() {
            case "5h": (duration, title) = (300, "5 小时")
            case "daily", "24h": (duration, title) = (1440, "日额度")
            case "weekly", "7d": (duration, title) = (10_080, "1 周")
            case "monthly": (duration, title) = (0, "月额度")
            default: continue
            }
            let id = "gemini-\(duration)"
            guard !windows.contains(where: { $0.id == id }) else { continue }
            let reset = bucket.resetTime.flatMap { try? Date($0, strategy: .iso8601) }
            windows.append(AIQuotaWindow(id: id, title: title, durationMinutes: duration,
                                         remainingPercent: fraction * 100, resetsAt: reset))
        }
        guard !windows.isEmpty else {
            return AIQuotaSnapshot(message: "未返回 Gemini 剩余比例")
        }
        windows.sort { ($0.durationMinutes == 0 ? Int.max : $0.durationMinutes) <
                       ($1.durationMinutes == 0 ? Int.max : $1.durationMinutes) }
        return AIQuotaSnapshot(windows: windows, updatedAt: now)
    }
}
