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
