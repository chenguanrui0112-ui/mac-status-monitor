import Foundation
import Testing

@testable import EdisonApp

@Suite("App version")
struct AppVersionTests {
    @Test("Bundle values are normalized")
    func readsAndNormalizesBundleVersionValues() {
        let version = AppVersion(
            infoDictionary: [
                "CFBundleShortVersionString": " 0.2.0 ",
                "CFBundleVersion": 2,
            ]
        )

        #expect(version.marketingVersion == "0.2.0")
        #expect(version.buildNumber == "2")
        #expect(version.clientVersion == "0.2.0")
        #expect(version.displayText == "版本 0.2.0 (2)")
    }

    @Test("Missing metadata does not invent a version")
    func missingVersionDoesNotInventAReleaseNumber() {
        let version = AppVersion(infoDictionary: [:])

        #expect(version.marketingVersion == nil)
        #expect(version.buildNumber == nil)
        #expect(version.clientVersion == "unknown")
        #expect(version.displayText == "版本未知")
    }

    @Test("Repository Info.plist remains the release source of truth")
    func repositoryInfoPlistVersion() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let infoPlistURL = packageRoot.appendingPathComponent("Resources/Info.plist")
        let data = try Data(contentsOf: infoPlistURL)
        let propertyList = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        )
        let infoDictionary = try #require(propertyList as? [String: Any])
        let version = AppVersion(infoDictionary: infoDictionary)

        #expect(version.marketingVersion == "0.2.0")
        #expect(version.buildNumber == "2")
        #expect(version.displayText == "版本 0.2.0 (2)")
    }
}
