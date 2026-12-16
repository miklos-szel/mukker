import GRDB
import XCTest
@testable import AppCore

final class ClipboardHistoryPagingTests: XCTestCase {
    private func insert(_ repo: ClipboardRepository, _ label: String, at time: Double,
                        pinned: Bool = false) throws -> Int64 {
        let item = ClipItem(id: nil, kind: .text, textContent: "needle " + label,
                            imagePath: nil, imageWidth: nil, imageHeight: nil,
                            previewText: label, sourceApp: nil,
                            createdAt: Date(timeIntervalSince1970: time), pinned: pinned,
                            contentHash: label, lastUsedAt: nil)
        return try XCTUnwrap(try repo.insertIfNew(item)?.id)
    }

    func testDeletedBoundaryStillContinuesInHistoryOrder() async throws {
        let repo = ClipboardRepository(database: try AppDatabase(inMemory: true))
        let oldest = try insert(repo, "oldest", at: 100)
        let middle = try insert(repo, "middle", at: 100)
        let newest = try insert(repo, "newest", at: 100)
        let pinned = try insert(repo, "pinned", at: 50, pinned: true)
        let first = try await repo.popupPage(query: "", after: nil, limit: 2, inlineBytes: 3_072)
        XCTAssertEqual(first.items.compactMap(\.id), [pinned, newest])
        let cursor = try XCTUnwrap(first.nextCursor)

        try repo.delete(id: newest)

        let next = try await repo.popupPage(query: "", after: cursor, limit: 2, inlineBytes: 3_072)
        XCTAssertEqual(next.items.compactMap(\.id), [middle, oldest])
        XCTAssertFalse(next.hasMore)
    }

    func testMovedSearchBoundaryDoesNotRepeatEarlierResults() async throws {
        let repo = ClipboardRepository(database: try AppDatabase(inMemory: true))
        let oldest = try insert(repo, "oldest", at: 100)
        let boundary = try insert(repo, "boundary", at: 200)
        let newest = try insert(repo, "newest", at: 300)
        let first = try await repo.popupPage(query: "needle", after: nil, limit: 2, inlineBytes: 3_072)
        XCTAssertEqual(first.items.compactMap(\.id), [newest, boundary])
        let cursor = try XCTUnwrap(first.nextCursor)

        try repo.bumpLastUsed(id: boundary, at: Date(timeIntervalSince1970: 400))

        let next = try await repo.popupPage(query: "needle", after: cursor, limit: 2, inlineBytes: 3_072)
        XCTAssertEqual(next.items.compactMap(\.id), [oldest])
        XCTAssertFalse(next.hasMore)
    }

    func testPopupContinuationSeeksTheHistoryIndexWithoutSorting() throws {
        let database = try AppDatabase(inMemory: true)
        let repo = ClipboardRepository(database: database)
        _ = try insert(repo, "boundary", at: 100)
        let cursor = try XCTUnwrap(try repo.recentForPopup(limit: 1, inlineBytes: 3_072).first?.cursor)
        try database.dbQueue.read { db in
            for searching in [false, true] {
                let request = ClipboardRepository.popupHistoryRequest(
                    pinned: false, after: cursor, limit: 32, inlineBytes: 3_072, searching: searching
                )
                let statement = try request.makePreparedRequest(db, forSingleResult: false).statement
                let rows = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + statement.sql,
                                            arguments: statement.arguments)
                let plan = rows.map { (row: Row) -> String in row["detail"] }.joined(separator: "\n")
                XCTAssertTrue(plan.contains("SEARCH") && plan.contains("idx_clip_order") && plan.contains("<expr><"), plan)
                XCTAssertFalse(plan.contains("TEMP B-TREE"), plan)
            }
        }
    }
}
