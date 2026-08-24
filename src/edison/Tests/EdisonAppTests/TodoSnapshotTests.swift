import Foundation
import Testing

@testable import EdisonApp

@Suite("Todo snapshot")
struct TodoSnapshotTests {
    @Test("A mutation error preserves the last successful data")
    func preservesLastKnownGoodData() {
        let updatedAt = Date(timeIntervalSince1970: 2_000_000_000)
        let original = TodoSnapshot(
            items: [
                TodoItem(
                    id: "redacted-id",
                    title: "保留这条待办",
                    dueDate: nil,
                    dueIncludesTime: false
                )
            ],
            totalIncomplete: 4,
            access: .authorized,
            updatedAt: updatedAt,
            message: nil
        )

        let failed = original.preservingData(withMessage: "临时失败")

        #expect(failed.items == original.items)
        #expect(failed.totalIncomplete == 4)
        #expect(failed.access == .authorized)
        #expect(failed.updatedAt == updatedAt)
        #expect(failed.message == "临时失败")
    }
}
