#if !SWIFT_PACKAGE
import XCTest
import CryptoKit
@testable import Asakai

/// Synthetic records and an ephemeral key. Never access the user's archive or keychain.
final class MeetingArchiveTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let key = SymmetricKey(size: .bits256)

    private func archive() -> MeetingArchive {
        let local = key
        return MeetingArchive(directory: folder) { _ in local }
    }

    private func record(_ name: String, _ time: TimeInterval) throws -> SavedMeeting {
        let row = Segment(id: UUID(), span: .init(start: 1, end: 2), japanese: "開発中", revision: 1,
                          translation: .translated("开发中"))
        return try XCTUnwrap(SavedMeeting(id: UUID(), startedAt: Date(timeIntervalSince1970: time),
                                         title: name, segments: [row]))
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    func testNoWriteOrKeyOnOpenOrDiscard() async throws {
        let store = MeetingArchive(directory: folder) { _ in throw MeetingArchive.Failure.unavailable }
        _ = try record("discard", 1)
        let empty = try await store.entries()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testExplicitSaveSurvivesReopenAndRefusesDuplicate() async throws {
        let first = try record("LOCAL_TITLE_123", 1)
        let store = archive()
        try await store.save(first)
        let url = folder.appendingPathComponent(first.id.uuidString + ".kmeet")
        let bytes = try Data(contentsOf: url)
        XCTAssertNil(bytes.range(of: Data(first.title.utf8)))
        XCTAssertNil(bytes.range(of: Data("開発中".utf8)))
        for item in [url, folder] {
            let attributes = try item.resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(attributes.isExcludedFromBackup, true)
        }
        do {
            try await store.save(first)
            XCTFail("duplicate must fail")
        } catch MeetingArchive.Failure.duplicate { }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        let reopened = try await archive().load(first.id)
        XCTAssertEqual(reopened, first)
    }

    func testSearchAndConfirmedIDsOnly() async throws {
        let store = archive()
        let first = try record("项目甲", 1), second = try record("项目乙", 2)
        try await store.save(first)
        try await store.save(second)
        let all = try await store.entries()
        XCTAssertEqual(all.map(\.id), [second.id, first.id])
        let matches = try await store.entries(query: "甲")
        XCTAssertEqual(matches.map(\.id), [first.id])
        try await store.delete([first.id])
        let left = try await store.entries(query: "开发")
        XCTAssertEqual(left.map(\.id), [second.id])
        let other = folder.appendingPathComponent("keep.txt")
        try Data([1]).write(to: other)
        let third = try record("后续保存", 3)
        try await store.save(third)
        try await store.delete(left.map(\.id))
        let final = try await store.entries()
        XCTAssertEqual(final.map(\.id), [third.id])
        try await store.delete(final.map(\.id))
        let empty = try await store.entries()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(try Data(contentsOf: other), Data([1]))
    }

    func testCorruptRecordDoesNotHideOtherMeetings() async throws {
        let store = archive()
        let damaged = try record("损坏样本", 1), good = try record("正常样本", 2)
        try await store.save(damaged)
        try await store.save(good)
        let url = folder.appendingPathComponent(damaged.id.uuidString + ".kmeet")
        try Data([1, 2, 3]).write(to: url)
        let all = try await store.entries()
        XCTAssertEqual(all.count, 2)
        XCTAssertNil(all.last?.date)
        let found = try await store.entries(query: "開発")
        XCTAssertEqual(found.map(\.id), [good.id])
        let loaded = try await store.load(good.id)
        XCTAssertEqual(loaded, good)
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))
    }

    func testLostKeyIsNotReplaced() async throws {
        let first = try record("已保存", 1)
        try await archive().save(first)
        let locked = MeetingArchive(directory: folder) { create in
            XCTAssertFalse(create)
            throw MeetingArchive.Failure.unavailable
        }
        let second = try record("不可写入", 2)
        do {
            try await locked.save(second)
            XCTFail("unavailable key must prevent saving")
        } catch MeetingArchive.Failure.unavailable { }
        let remaining = try await archive().entries()
        XCTAssertEqual(remaining.map(\.id), [first.id])
    }
}
#endif
