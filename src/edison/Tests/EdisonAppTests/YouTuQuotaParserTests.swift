import Foundation
import Testing

@testable import EdisonApp

@Suite("YouTu quota parser")
struct YouTuQuotaParserTests {
    @Test("Subscription headers validate and combine traffic")
    func parsesSubscriptionHeader() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let snapshot = try YouTuQuotaParser.parseHeader(
            "upload=1500; download=2500; total=10000; expire=2100000000", readAt: now
        )
        #expect(snapshot.usedBytes == 4000)
        #expect(snapshot.totalBytes == 10000)
        #expect(snapshot.cacheUpdatedAt == now)
        #expect(throws: YouTuQuotaParsingError.self) {
            try YouTuQuotaParser.parseHeader("upload=1; total=10", readAt: now)
        }
        #expect(throws: YouTuQuotaParsingError.self) {
            try YouTuQuotaParser.parseHeader("upload=9223372036854775807; download=1; total=10", readAt: now)
        }
    }

    @Test("A complete row produces a deterministic snapshot")
    func parsesCompleteRow() throws {
        let readAt = Date(timeIntervalSince1970: 2_000_000_000)
        let snapshot = try YouTuQuotaParser.parse(
            Data(Self.completeRow.utf8),
            readAt: readAt
        )

        #expect(snapshot.usedBytes == 4_000)
        #expect(snapshot.totalBytes == 10_000)
        #expect(snapshot.expiresAt == Date(timeIntervalSince1970: 2_100_000_000))
        #expect(snapshot.cacheUpdatedAt == Date(timeIntervalSince1970: 1_900_000_000))
        #expect(snapshot.readAt == readAt)
        #expect(snapshot.message == nil)
    }

    @Test("Missing rows and required fields stay distinguishable")
    func rejectsMissingData() {
        #expect(parseError(Data("[]".utf8)) == .noQuotaData)
        #expect(
            parseError(Data(#"[{"upload":100,"total":1000}]"#.utf8))
                == .invalidPayload
        )
    }

    @Test("Invalid numeric ranges are treated as no quota")
    func rejectsInvalidRanges() {
        let data = Data(
            #"[{"upload":-1,"download":20,"total":1000,"expire":null,"last_update":null}]"#.utf8
        )
        #expect(parseError(data) == .noQuotaData)
    }

    @Test("Upload plus download overflow is rejected")
    func rejectsUsedBytesOverflow() {
        let data = Data(
            #"[{"upload":9223372036854775807,"download":1,"total":9223372036854775807,"expire":null,"last_update":null}]"#.utf8
        )
        #expect(parseError(data) == .usedBytesOverflow)
    }

    private func parseError(_ data: Data) -> YouTuQuotaParsingError? {
        do {
            _ = try YouTuQuotaParser.parse(
                data,
                readAt: Date(timeIntervalSince1970: 0)
            )
            return nil
        } catch let error as YouTuQuotaParsingError {
            return error
        } catch {
            return nil
        }
    }

    private static let completeRow = """
        [
          {
            "upload": 1500,
            "download": 2500,
            "total": 10000,
            "expire": 2100000000,
            "last_update": 1900000000
          }
        ]
        """
}
