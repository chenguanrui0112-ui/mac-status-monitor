import Foundation

enum YouTuQuotaParsingError: Error, Equatable, Sendable {
    case invalidPayload
    case noQuotaData
    case usedBytesOverflow
}

struct YouTuQuotaRow: Decodable, Equatable, Sendable {
    let upload: Int64
    let download: Int64
    let total: Int64
    let expire: Int64?
    let lastUpdate: Int64?

    enum CodingKeys: String, CodingKey {
        case upload
        case download
        case total
        case expire
        case lastUpdate = "last_update"
    }
}

enum YouTuQuotaParser {
    static func parseHeader(_ header: String, readAt: Date) throws -> YouTuQuotaSnapshot {
        var values: [String: Int64] = [:]
        for field in header.split(separator: ";") {
            let pair = field.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            let key = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
            if let value = Int64(pair[1].trimmingCharacters(in: .whitespaces)) {
                values[key] = value
            }
        }
        guard let upload = values["upload"], let download = values["download"],
              let total = values["total"] else { throw YouTuQuotaParsingError.invalidPayload }
        let row: [String: Any] = ["upload": upload, "download": download, "total": total,
                                  "expire": values["expire"] as Any? ?? NSNull(),
                                  "last_update": Int64(readAt.timeIntervalSince1970)]
        return try parse(JSONSerialization.data(withJSONObject: [row]), readAt: readAt)
    }

    static func parse(_ data: Data, readAt: Date) throws -> YouTuQuotaSnapshot {
        let rows: [YouTuQuotaRow]
        do {
            rows = try JSONDecoder().decode([YouTuQuotaRow].self, from: data)
        } catch {
            throw YouTuQuotaParsingError.invalidPayload
        }

        guard let row = rows.first,
              row.upload >= 0,
              row.download >= 0,
              row.total > 0 else {
            throw YouTuQuotaParsingError.noQuotaData
        }

        let (usedBytes, overflowed) = row.upload.addingReportingOverflow(row.download)
        guard !overflowed else {
            throw YouTuQuotaParsingError.usedBytesOverflow
        }

        return YouTuQuotaSnapshot(
            usedBytes: usedBytes,
            totalBytes: row.total,
            expiresAt: row.expire.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            cacheUpdatedAt: row.lastUpdate.map {
                Date(timeIntervalSince1970: TimeInterval($0))
            },
            readAt: readAt,
            message: nil
        )
    }
}
