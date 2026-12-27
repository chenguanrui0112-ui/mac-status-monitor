import AppKit
import Testing
@testable import EdisonApp

@Suite("Offline usage app identities")
struct UsageAppIdentityTests {
    @Test func mirroredAppRequiresExactIdentifierAndRejectsEscapingFiles() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/phone-icons-" + UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let dir = root.appendingPathComponent("stub/Data/Library/Caches/Placeholders-v2.noindex")
        let cache = MirroredAppIcons(containers: root)
        func stub(_ folder: String, _ id: String, _ title: String, flat: Bool) throws -> URL {
            let url = dir.appendingPathComponent(folder + "/Stub.app" + (flat ? "" : "/Contents"))
            let images = flat ? url : url.appendingPathComponent("Resources")
            try fm.createDirectory(at: images, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleDisplayName": title,
                "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["../NotAnIcon", "Mark"]]]]
            try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
                .write(to: url.appendingPathComponent("Info.plist"))
            return images.appendingPathComponent("Mark@2x.png")
        }
        let first = try stub("com.example.video-1", "com.example.Video", "旧版本", flat: false)
        let second = try stub("com.example.video-10", "com.example.video", "测试视频", flat: true)
        _ = try stub("com.example.video-12", "com.other.video", "未匹配", flat: true)
        let third = try stub("com.sample.phone-3", "com.sample.phone", "另一应用", flat: false)
        for file in [first, second, third] { try Data([42]).write(to: file) }
        let match = await cache.find("COM.Example.Video")
        #expect(match?.title == "测试视频")
        #expect(match?.artwork?.path == second.path)
        #expect(await cache.find("com.sample.phone")?.artwork?.path == third.path)
        #expect(await cache.find("com.example") == nil)
        #expect(await cache.find("com.other.video") == nil)
        #expect(await cache.find("../com.example.video") == nil)
        try fm.removeItem(at: second)
        try fm.createSymbolicLink(at: second, withDestinationURL: first)
        #expect(await cache.find("com.example.video")?.artwork == nil)
    }
}
