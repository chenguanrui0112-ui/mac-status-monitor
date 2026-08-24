import Testing

@testable import EdisonApp

@Suite("Codex rate-limit parser")
struct CodexRateLimitParserTests {
    @Test("Codex buckets are parsed and sorted by duration")
    func parsesCodexBucketsAndSortsWindowsByDuration() throws {
        let response: [String: Any] = [
            "result": [
                "rateLimitsByLimitId": [
                    "not-codex": [
                        "primary": [
                            "usedPercent": 99,
                            "windowDurationMins": 60,
                        ]
                    ],
                    "codex-main": [
                        "primary": [
                            "usedPercent": 25.5,
                            "windowDurationMins": 300,
                            "resetsAt": 2_000_000_000,
                        ],
                        "secondary": [
                            "usedPercent": "80",
                            "windowDurationMins": "10080",
                            "resetsAt": "2000003600",
                        ],
                    ],
                ]
            ]
        ]

        let windows = CodexRateLimitParser().parse(response)
        let first = try #require(windows.first)
        let last = try #require(windows.last)

        #expect(windows.map(\.durationMinutes) == [300, 10_080])
        #expect(windows.map(\.title) == ["5 小时", "1 周"])
        #expect(abs(first.remainingPercent - 74.5) < 0.001)
        #expect(abs(last.remainingPercent - 20) < 0.001)
        let firstReset = try #require(first.resetsAt)
        #expect(abs(firstReset.timeIntervalSince1970 - 2_000_000_000) < 0.001)
    }

    @Test("Legacy buckets are supported and percentages are clamped")
    func fallsBackToLegacyBucketAndClampsRemainingPercentage() throws {
        let response: [String: Any] = [
            "result": [
                "rateLimits": [
                    "limitName": "Legacy quota",
                    "primary": [
                        "usedPercent": -20,
                        "windowDurationMins": 0,
                    ],
                    "secondary": [
                        "usedPercent": 140,
                        "windowDurationMins": 60,
                    ],
                ]
            ]
        ]

        let windows = CodexRateLimitParser().parse(response)
        let last = try #require(windows.last)

        #expect(windows.map(\.durationMinutes) == [60, 0])
        #expect(windows.map(\.remainingPercent) == [0, 100])
        #expect(last.title == "Legacy quota")
    }

    @Test("Malformed and unrelated responses are rejected")
    func rejectsMalformedAndNonCodexResponses() {
        let malformed: [String: Any] = [
            "result": [
                "rateLimitsByLimitId": [
                    "codex-main": [
                        "primary": [
                            "usedPercent": "nan",
                            "windowDurationMins": 300,
                        ]
                    ]
                ]
            ]
        ]
        let unrelated: [String: Any] = [
            "result": [
                "rateLimitsByLimitId": [
                    "image-generation": [
                        "primary": [
                            "usedPercent": 20,
                            "windowDurationMins": 300,
                        ]
                    ]
                ]
            ]
        ]

        #expect(CodexRateLimitParser().parse(malformed).isEmpty)
        #expect(CodexRateLimitParser().parse(unrelated).isEmpty)
    }
}
