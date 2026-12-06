import XCTest
@testable import Joe_s_Mac_Monitor

final class StorageInsightsTests: XCTestCase {
    func testInspectorRanksFilesAndFoldersAndHonorsEntryLimit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(repeating: 1, count: 12).write(to: root.appendingPathComponent("large.bin"))
        try Data(repeating: 1, count: 3).write(to: root.appendingPathComponent("small.bin"))
        let folder = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8).write(to: folder.appendingPathComponent("inside.bin"))

        let result = StorageInspector.inspect(root: root, maximumEntries: 2)
        XCTAssertEqual(result?.entries.count, 2)
        XCTAssertEqual(result?.entries.first?.name, "large.bin")
        XCTAssertEqual(result?.totalBytes, 23)
        XCTAssertEqual(result?.hiddenEntryCount, 1)
    }

    func testInspectorStopsWhenCancelled() throws {
        let root = FileManager.default.temporaryDirectory
        XCTAssertNil(StorageInspector.inspect(root: root, shouldCancel: { true }))
    }

    func testUnreadableFolderReturnsNil() {
        XCTAssertNil(StorageInspector.inspect(root: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")))
    }

    /// Drilldown must never climb above the folder the user chose.
    func testStrictDescendantBoundary() {
        let root = URL(fileURLWithPath: "/Users/me/Projects")
        XCTAssertTrue(isStrictDescendant(URL(fileURLWithPath: "/Users/me/Projects/App"), of: root))
        XCTAssertFalse(isStrictDescendant(root, of: root))
        XCTAssertFalse(isStrictDescendant(URL(fileURLWithPath: "/Users/me"), of: root))
        XCTAssertFalse(isStrictDescendant(URL(fileURLWithPath: "/Users/me/ProjectsOld"), of: root))
    }

    func testCapacityUsedFractionIsClamped() {
        XCTAssertEqual(StorageCapacity(volumeName: "Disk", totalBytes: 1_000, availableBytes: 250).usedFraction, 0.75)
        XCTAssertEqual(StorageCapacity(volumeName: "Disk", totalBytes: 0, availableBytes: 0).usedFraction, 0)
    }
}
