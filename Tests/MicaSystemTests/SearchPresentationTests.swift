import XCTest
import MicaCore
@testable import Mica

final class SearchPresentationTests: XCTestCase, @unchecked Sendable {
    func testShortChineseQueriesAndRepeatedMatchesPreserveOriginalText() {
        let text = "剪贴板记录与剪贴板历史"
        let twoCharacters = SearchPresentation.matchRanges(in: text, query: "剪贴")
        XCTAssertEqual(twoCharacters.map { String(text[$0]) }, ["剪贴", "剪贴"])
        XCTAssertEqual(SearchPresentation.matchRanges(in: text, query: "板").count, 2)
        XCTAssertTrue(SearchPresentation.matchRanges(in: text, query: " \n ").isEmpty)
    }

    func testCaseInsensitiveMatchingKeepsCaseAndTreatsMetacharactersLiterally() {
        let text = "prefix A+B*(x)?[1] / a+b*(X)?[1] suffix"
        let matches = SearchPresentation.matchRanges(in: text, query: " a+b*(x)?[1] ")
        XCTAssertEqual(matches.map { String(text[$0]) }, ["A+B*(x)?[1]", "a+b*(X)?[1]"])
        XCTAssertTrue(SearchPresentation.matchRanges(in: text, query: ".*").isEmpty)
        XCTAssertEqual(SearchPresentation.matchRanges(in: "literal %_\\ token", query: "%_\\").count, 1)
    }

    func testUnicodeMatchingDoesNotSplitComposedCharactersOrEmojiFamilies() {
        let text = "Cafe\u{301} · CAFÉ · résumé"
        let matches = SearchPresentation.matchRanges(in: text, query: "café")
        XCTAssertEqual(matches.map { String(text[$0]) }, ["Cafe\u{301}", "CAFÉ"])
        XCTAssertTrue(SearchPresentation.matchRanges(in: text, query: "resume").isEmpty)
        let family = "before 👩‍👩‍👧‍👦 after"
        let familyMatches = SearchPresentation.matchRanges(in: family, query: "👩")
        XCTAssertEqual(familyMatches.map { String(family[$0]) }, ["👩‍👩‍👧‍👦"])
    }

    func testSnippetFindsDeepMatchAndUsesBoundedCompleteCharacters() {
        let text = String(repeating: "前", count: 500) + "TARGET" + String(repeating: "后", count: 500)
        let excerpt = SearchPresentation.snippet(text, query: "target", limit: 60)
        XCTAssertTrue(excerpt.contains("TARGET"))
        XCTAssertTrue(excerpt.hasPrefix("…"))
        XCTAssertTrue(excerpt.hasSuffix("…"))
        XCTAssertEqual(excerpt.count, 62) // content plus two truncation markers
        let emoji = SearchPresentation.snippet("👩‍👩‍👧‍👦🐕🐾 tail", query: "", limit: 2)
        XCTAssertEqual(emoji, "👩‍👩‍👧‍👦🐕…")
        XCTAssertEqual(SearchPresentation.snippet("短文本", query: "", limit: 10), "短文本")
        let paragraphs = SearchPresentation.snippet("one\ntwo\nthree\nfour\n发布计划在周五", query: "计划", limit: 60)
        XCTAssertEqual(paragraphs, "…发布计划在周五")
        let oneLine = SearchPresentation.snippet(text, query: "target", limit: 120, leadingContext: 6)
        XCTAssertTrue(oneLine.hasPrefix("…" + String(repeating: "前", count: 6) + "TARGET"))
    }

    func testOCRMatchProvidesReasonAndContextRatherThanImageTitle() {
        let item = ClipItem(kind: .image, title: "Screenshot", ocrText: String(repeating: "无关内容", count: 90) + "发布计划：周五。")
        let excerpt = SearchPresentation.excerpt(for: item, query: "计划", limit: 30)
        XCTAssertEqual(excerpt.origin, .ocr)
        XCTAssertTrue(excerpt.isMatch)
        XCTAssertTrue(excerpt.text.contains("发布计划"))
        XCTAssertLessThanOrEqual(excerpt.text.count, 32)
    }

    func testExcerptFindsSourceAndTitleMatchesWhenBodyDoesNotMatch() {
        let item = ClipItem(kind: .text, title: "Special title", text: "Body", sourceBundleID: "com.example.notes", sourceName: "Notes")
        XCTAssertEqual(SearchPresentation.excerpt(for: item, query: "special").origin, .title)
        XCTAssertEqual(SearchPresentation.excerpt(for: item, query: "notes").origin, .source)
        XCTAssertEqual(SearchPresentation.excerpt(for: item, query: "example").text, "com.example.notes")
        XCTAssertFalse(SearchPresentation.excerpt(for: item, query: "missing").isMatch)
    }

    @MainActor func testFilterSummarySurvivesCollapsedControlsAndIndividualRemoval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-search-filters-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(root: root, demoMode: true)
        model.settings.language = "en"
        model.searchText = "cat"; model.kindFilter = .image
        model.sources = [.init(bundleID: "com.apple.Safari", name: "Safari")]
        model.sourceFilter = "com.apple.Safari"; model.dateFilter = 7
        model.showFilters = false
        XCTAssertEqual(model.activeSearchFilters.map(\.id), [.query, .kind, .source, .date])
        XCTAssertEqual(model.activeSearchFilters.map(\.label), ["“cat”", "Image", "Safari", "Last 7 days"])
        model.clearSearchFilter(.source)
        XCTAssertNil(model.sourceFilter)
        XCTAssertEqual(model.searchText, "cat")
        XCTAssertEqual(model.kindFilter, .image)
        XCTAssertEqual(model.dateFilter, 7)
        XCTAssertEqual(model.activeSearchFilters.map(\.id), [.query, .kind, .date])
        await model.shutdown()
    }

    @MainActor func testClearSearchAndFiltersKeepsCollectionAndFavoriteNavigationScope() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-search-clear-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(root: root, demoMode: true)
        let boardID = UUID()
        model.selectedBoardID = boardID
        model.searchText = "image"; model.kindFilter = .image
        model.sourceFilter = "missing.app"; model.dateFilter = 30
        XCTAssertEqual(model.activeSearchFilters.first(where: { $0.id == .source })?.label, "missing.app")
        model.clearSearchAndFilters()
        XCTAssertTrue(model.activeSearchFilters.isEmpty)
        XCTAssertEqual(model.selectedBoardID, boardID)
        model.selectFavorites(); model.searchText = "another query"
        model.clearSearchAndFilters()
        XCTAssertTrue(model.favoritesOnly)
        XCTAssertNil(model.selectedBoardID)
        model.settings.language = "zh-Hans"
        model.dateFilter = 1
        XCTAssertEqual(model.activeSearchFilters.first?.label, "今天")
        model.clearSearchFilter(.date)
        XCTAssertTrue(model.activeSearchFilters.isEmpty)
        await model.shutdown()
    }
}
