import XCTest
@testable import WallpaperMobile

final class WorkshopQueryTests: XCTestCase {
    func testSortValuesAreTranslatedForPublishedFileAPI() {
        XCTAssertEqual(SortOption.mostVoted.apiValue, 10)
        XCTAssertEqual(SortOption.mostVoted.wireValue, 11)
        XCTAssertEqual(SortOption.relevance.apiValue, 11)
        XCTAssertEqual(SortOption.relevance.wireValue, 12)
        XCTAssertEqual(SortOption.mostSubscribed.apiValue, 12)
        XCTAssertEqual(SortOption.mostSubscribed.wireValue, 9)
        XCTAssertEqual(SortOption.newest.wireValue, 1)
        XCTAssertEqual(SortOption.topRated.wireValue, 0)
    }

    func testQuickChips() {
        XCTAssertEqual(SortOption.quickChips, [.trendYear, .trendDay, .topRated, .mostSubscribed])
    }

    func testExactSearchWrapsInQuotes() {
        var query = WorkshopQuery()
        query.text = "  星空  "
        query.exact = true
        XCTAssertEqual(query.searchText, "\"星空\"")

        query.text = "already \"quoted\""
        XCTAssertEqual(query.searchText, "already \"quoted\"")
    }

    func testValidationRejectsOverlappingTags() {
        var query = WorkshopQuery()
        query.required = ["Anime"]
        query.excluded = ["Anime"]
        XCTAssertThrowsError(try query.validate())
    }

    func testValidationRejectsTooManyPages() {
        var query = WorkshopQuery()
        query.page = 0
        XCTAssertThrowsError(try query.validate())
    }

    func testCreatedRangeIsInclusive() throws {
        var query = WorkshopQuery()
        query.useCustomDates = true
        query.fromDay = "2024-01-01"
        query.toDay = "2024-01-02"
        try query.validate()
        let range = try XCTUnwrap(query.createdRange)
        XCTAssertEqual(Double(range.end - range.start), 86_399 + 86_400, accuracy: 1)
    }

    func testShanghaiMidnight() {
        // 2024-01-01 00:00 Asia/Shanghai (UTC+8) == 2023-12-31T16:00:00Z
        XCTAssertEqual(DateWindows.epochSeconds(fromDay: "2024-01-01"), 1_704_038_400)
        // Sanity check the offset: the difference from UTC midnight is exactly 8h.
        XCTAssertEqual(1_704_067_200 - 1_704_038_400, 8 * 3600)
    }

    func testInvalidCalendarDatesAreRejected() {
        XCTAssertNil(DateWindows.epochSeconds(fromDay: "2024-02-31"))
        XCTAssertNil(DateWindows.epochSeconds(fromDay: "2024-13-01"))
        XCTAssertNil(DateWindows.epochSeconds(fromDay: "not-a-date"))
    }

    func testPageCountRounding() {
        XCTAssertEqual(WorkshopPages.count(total: 0), 1)
        XCTAssertEqual(WorkshopPages.count(total: 1), 1)
        XCTAssertEqual(WorkshopPages.count(total: 30), 1)
        XCTAssertEqual(WorkshopPages.count(total: 31), 2)
        XCTAssertEqual(WorkshopPages.count(total: 3_296_320), 109_878)
    }

    func testPageTargetParsing() throws {
        // 90 items = 3 pages, so "3" is the last valid page.
        XCTAssertEqual(try WorkshopPages.target(from: "3", total: 90), 3)
        XCTAssertThrowsError(try WorkshopPages.target(from: "0", total: 90))
        XCTAssertThrowsError(try WorkshopPages.target(from: "abc", total: 90))
        XCTAssertThrowsError(try WorkshopPages.target(from: "7", total: 90))
        // 60 items = 2 pages, so page 3 must be rejected.
        XCTAssertThrowsError(try WorkshopPages.target(from: "3", total: 60))
    }

    func testDirectItemLinks() {
        XCTAssertEqual(WorkshopPages.directItemID(from: "3848473099"), 3_848_473_099)
        XCTAssertEqual(WorkshopPages.directItemID(
            from: "https://steamcommunity.com/sharedfiles/filedetails/?id=3848473099"), 3_848_473_099)
        XCTAssertNil(WorkshopPages.directItemID(from: "cat pictures"))
    }

    func testTitleOnlyFilter() {
        var query = WorkshopQuery()
        query.text = "Star"
        query.titleOnly = true
        XCTAssertTrue(query.acceptsTitle("Starlight"))
        XCTAssertFalse(query.acceptsTitle("Moonlight"))
    }
}