import XCTest
@testable import AppCore

final class FastAppendMergeTests: XCTestCase {
    func testSpaceSeparator() {
        XCTAssertEqual(FastAppendService.merge(previous: "Hello", current: "World", separator: .space),
                       "Hello World")
    }

    func testNewlineSeparator() {
        XCTAssertEqual(FastAppendService.merge(previous: "Hello", current: "World", separator: .newline),
                       "Hello\nWorld")
    }

    func testNoSeparator() {
        XCTAssertEqual(FastAppendService.merge(previous: "Hello", current: "World", separator: .none),
                       "HelloWorld")
    }

    @MainActor
    func testApplyMergeUpdatesTargetAndDeletesUnpinnedFragment() throws {
        let db = try AppDatabase(inMemory: true)
        let repo = ClipboardRepository(database: db)
        let cache = ClipboardCache(repository: repo)
        let t0 = Date(timeIntervalSince1970: 1_000)
        let first = try XCTUnwrap(repo.insertIfNew(ClipItem(
            id: nil, kind: .text, textContent: "Hello",
            imagePath: nil, imageWidth: nil, imageHeight: nil,
            previewText: "Hello", sourceApp: nil, createdAt: t0,
            pinned: false, contentHash: ContentHash.sha256Hex("Hello"), lastUsedAt: nil
        )))
        let second = try XCTUnwrap(repo.insertIfNew(ClipItem(
            id: nil, kind: .text, textContent: "World",
            imagePath: nil, imageWidth: nil, imageHeight: nil,
            previewText: "World", sourceApp: nil, createdAt: t0.addingTimeInterval(5),
            pinned: false, contentHash: ContentHash.sha256Hex("World"), lastUsedAt: nil
        )))
        cache.loadAll()

        let merged = FastAppendService.merge(previous: "Hello", current: "World", separator: .space)
        XCTAssertTrue(FastAppendService.applyMerge(target: first, fragment: second,
                                                   merged: merged, repository: repo, cache: cache))

        let rows = try repo.recent(limit: 10)
        XCTAssertEqual(rows.count, 1, "transient second-copy fragment should be removed")
        XCTAssertEqual(rows.first?.textContent, "Hello World")
        XCTAssertEqual(cache.items.count, 1)
        XCTAssertEqual(cache.items.first?.textContent, "Hello World")
    }

    @MainActor
    func testApplyMergePreservesUniqueHashWhenMergedAlreadyExists() throws {
        let db = try AppDatabase(inMemory: true)
        let repo = ClipboardRepository(database: db)
        let cache = ClipboardCache(repository: repo)
        let t0 = Date(timeIntervalSince1970: 1_000)
        let existingMerged = try XCTUnwrap(repo.insertIfNew(ClipItem(
            id: nil, kind: .text, textContent: "Hello World",
            imagePath: nil, imageWidth: nil, imageHeight: nil,
            previewText: "Hello World", sourceApp: nil, createdAt: t0,
            pinned: false, contentHash: ContentHash.sha256Hex("Hello World"), lastUsedAt: nil
        )))
        let first = try XCTUnwrap(repo.insertIfNew(ClipItem(
            id: nil, kind: .text, textContent: "Hello",
            imagePath: nil, imageWidth: nil, imageHeight: nil,
            previewText: "Hello", sourceApp: nil, createdAt: t0.addingTimeInterval(5),
            pinned: false, contentHash: ContentHash.sha256Hex("Hello"), lastUsedAt: nil
        )))
        let second = try XCTUnwrap(repo.insertIfNew(ClipItem(
            id: nil, kind: .text, textContent: "World",
            imagePath: nil, imageWidth: nil, imageHeight: nil,
            previewText: "World", sourceApp: nil, createdAt: t0.addingTimeInterval(10),
            pinned: false, contentHash: ContentHash.sha256Hex("World"), lastUsedAt: nil
        )))
        cache.loadAll()

        XCTAssertTrue(FastAppendService.applyMerge(target: first, fragment: second,
                                                   merged: "Hello World", repository: repo, cache: cache))

        let rows = try repo.recent(limit: 10)
        let hashes = rows.map(\.contentHash)
        XCTAssertEqual(Set(hashes).count, hashes.count, "no duplicate contentHash rows")
        XCTAssertEqual(rows.first?.id, existingMerged.id, "existing merged row bumped to top")
        XCTAssertFalse(rows.contains(where: { $0.id == second.id }), "fragment removed")
    }
}
