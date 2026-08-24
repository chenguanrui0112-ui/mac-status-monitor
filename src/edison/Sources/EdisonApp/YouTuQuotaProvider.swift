import Foundation

struct YouTuQuotaProvider: Sendable {
    func snapshot() async -> YouTuQuotaSnapshot {
        await YouTuQuotaQuery().run()
    }
}

private struct YouTuQuotaQuery {
    private static let commandTimeout: TimeInterval = 2.0
    private static let maximumOutputSize = 1_048_576

    private let databaseURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.youtu.app/database.sqlite")

    func run() async -> YouTuQuotaSnapshot {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else {
            return YouTuQuotaSnapshot(message: "未找到 YouTu 本地数据")
        }

        do {
            let result = try await ProcessRunner.run(
                executableURL: URL(fileURLWithPath: "/usr/bin/sqlite3"),
                arguments: [
                    "-readonly",
                    "-json",
                    databaseURL.path,
                    Self.query
                ],
                timeout: Self.commandTimeout,
                outputLimit: Self.maximumOutputSize
            )

            guard result.exitedNormally, result.terminationStatus == 0 else {
                let detail = String(data: result.standardError, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return YouTuQuotaSnapshot(
                    message: detail?.isEmpty == false ? "YouTu 数据暂时忙碌" : "无法读取 YouTu 数据"
                )
            }

            return try YouTuQuotaParser.parse(result.standardOutput, readAt: Date())
        } catch is CancellationError {
            return YouTuQuotaSnapshot(message: "刷新已取消")
        } catch ProcessRunnerError.timedOut {
            return YouTuQuotaSnapshot(message: "读取 YouTu 数据超时")
        } catch YouTuQuotaParsingError.noQuotaData {
            return YouTuQuotaSnapshot(message: "YouTu 暂无额度数据")
        } catch YouTuQuotaParsingError.usedBytesOverflow {
            return YouTuQuotaSnapshot(message: "YouTu 额度数据异常")
        } catch {
            return YouTuQuotaSnapshot(message: "无法读取 YouTu 数据")
        }
    }

    private static let query = """
        SELECT
            CAST(json_extract(subscription_info, '$.upload') AS INTEGER) AS upload,
            CAST(json_extract(subscription_info, '$.download') AS INTEGER) AS download,
            CAST(json_extract(subscription_info, '$.total') AS INTEGER) AS total,
            CAST(json_extract(subscription_info, '$.expire') AS INTEGER) AS expire,
            CAST(last_update_date AS INTEGER) AS last_update
        FROM profiles
        WHERE subscription_info IS NOT NULL
        ORDER BY last_update_date DESC
        LIMIT 1;
        """
}
