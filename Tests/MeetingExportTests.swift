import XCTest
#if SWIFT_PACKAGE
@testable import AsakaiCore
#else
import CoreTransferable
import UniformTypeIdentifiers
@testable import Asakai
#endif

final class MeetingExportTests: XCTestCase {
    private var sample: MeetingExport {
        MeetingExport(lines: [
            .init(startUS: 3_661_900_000, japanese: "確認します。", chinese: "我来确认。"),
            .init(startUS: 3_665_000_000, japanese: "調査中です。", chinese: nil)
        ], startedAt: Date(timeIntervalSince1970: 0), title: "练习/甲")
    }

    private var organized: MeetingExport {
        var value = sample
        let sources = MeetingDigest.sources(value.lines)
        value.items = [
            .init(source: sources[0], kind: .task, text: "检查清单", generated: true,
                  owner: "甲", deadline: "5時まで"),
            .init(source: sources[1], kind: .progress, text: "调查中", generated: false,
                  owner: nil, deadline: nil)
        ]
        return value
    }

    func testOnlyExplicitPartsCanBeExported() throws {
        let file = sample
        XCTAssertEqual(file.defaults, [.japanese, .chinese])
        XCTAssertNil(file.render(.text, parts: []))
        XCTAssertNil(file.render(.markdown, parts: [.tasks, .summary]))
        let ja = try XCTUnwrap(file.render(.text, parts: [.japanese]))
        XCTAssertTrue(ja.contains("確認します。"))
        XCTAssertTrue(ja.contains("調査中です。"))
        XCTAssertFalse(ja.contains("我来确认"))
        XCTAssertFalse(ja.contains("练习/甲"))
        XCTAssertTrue(ja.contains("01:01:01"))
        let zh = try XCTUnwrap(file.render(.text, parts: [.chinese], includeTitle: true))
        XCTAssertTrue(zh.contains("练习/甲"))
        XCTAssertTrue(zh.contains("我来确认。"))
        XCTAssertTrue(zh.contains("暂无译文"))
        XCTAssertFalse(zh.contains("調査中"))
        XCTAssertFalse(zh.contains("確認します"))
    }

    func testNoTranslationDoesNotInventContent() {
        let file = MeetingExport(lines: Array(sample.lines.suffix(1)), startedAt: Date())
        XCTAssertEqual(file.defaults, [.japanese])
        XCTAssertNil(file.render(.text, parts: [.chinese]))
        XCTAssertNil(MeetingExport(lines: [], startedAt: Date()).render(.text, parts: [.japanese]))
    }

    func testDigestOnlyKeepsReferenceAndExplicitEdits() throws {
        var file = organized
        XCTAssertEqual(file.defaults, [.summary, .tasks])
        let task = file.items[0].id
        file.owners[task] = "乙"
        file.reviewed.insert(task)
        let text = try XCTUnwrap(file.render(.text, parts: [.tasks]))
        for expected in ["负责人（手动）　乙", "5時まで", "已核对原文", "AI · 来源 #1 · 01:01:01"] {
            XCTAssertTrue(text.contains(expected))
        }
        for other in ["甲", "调查中", "確認します", "我来确认", "任务已完成"] {
            XCTAssertFalse(text.contains(other))
        }
        file.owners[task] = "   "
        let cleared = try XCTUnwrap(file.render(.text, parts: [.tasks]))
        XCTAssertTrue(cleared.contains("待确认"))
        XCTAssertFalse(cleared.contains("甲"))
        let summary = try XCTUnwrap(file.render(.markdown, parts: [.summary]))
        XCTAssertTrue(summary.contains("## 进行中"))
        XCTAssertTrue(summary.contains("摘录 · 来源 #2"))
        XCTAssertFalse(summary.contains("检查清单"))
        XCTAssertFalse(summary.contains("調査中"))
    }

    func testMarkdownEscapesUntrustedTextAndUsesNeutralFilename() throws {
        let label = "练习\n# 标题 ![图](x) <img> " + String(repeating: "*", count: 3)
        let file = MeetingExport(lines: [.init(startUS: -1, japanese: label, chinese: nil)],
                                 startedAt: Date(), title: label)
        let md = try XCTUnwrap(file.render(.markdown, parts: [.japanese], includeTitle: true))
        XCTAssertTrue(md.contains("00:00:00"))
        XCTAssertTrue(md.contains(#"\!\[图\]\(x\)"#))
        XCTAssertFalse(md.contains("<img>"))
        XCTAssertFalse(md.contains("\n# 标题"))
        XCTAssertTrue(file.fileName(.markdown).hasSuffix(".md"))
        XCTAssertTrue(file.fileName(.text).hasSuffix(".txt"))
        XCTAssertFalse(file.fileName(.text).contains("练习"))
        let text = try XCTUnwrap(file.render(.text, parts: [.japanese]))
        XCTAssertTrue(text.contains("![图](x)"))
        XCTAssertEqual(String(data: Data(text.utf8), encoding: .utf8), text)
    }

    func testFullExportPreservesAllRowsInOrder() throws {
        let lines = (0..<5000).map {
            SavedMeeting.Line(startUS: Int64($0) * 1_000_000, japanese: "字幕 \($0)", chinese: nil)
        }
        let file = MeetingExport(lines: lines, startedAt: Date())
        let text = try XCTUnwrap(file.render(.text, parts: file.defaults))
        XCTAssertTrue(text.contains("第 1 条 · 00:00:00\n日　字幕 0"))
        XCTAssertTrue(text.hasSuffix("第 5000 条 · 01:23:19\n日　字幕 4999\n"))
        XCTAssertEqual(text.components(separatedBy: "日　字幕 ").count, 5001)
    }

    #if !SWIFT_PACKAGE
    func testSystemTransferMatchesPreviewBytes() async throws {
        let file = organized
        for style in MeetingExport.Format.allCases {
            let preview = try XCTUnwrap(file.render(style, parts: file.available))
            let doc = ExportDocument(name: file.fileName(style), content: preview, format: style)
            let data = try await doc.exported(as: doc.type)
            XCTAssertEqual(data, Data(preview.utf8))
            XCTAssertEqual(doc.type.preferredFilenameExtension, style.suffix)
        }
    }
    #endif
}
