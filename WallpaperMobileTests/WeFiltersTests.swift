import XCTest
@testable import WallpaperMobile

final class WeFiltersTests: XCTestCase {
    func testDefaultsExcludeAdultAndUnspecified() {
        XCTAssertEqual(FilterSettings.default.excluded, ["Questionable", "Mature", "Unspecified"])
        XCTAssertTrue(FilterSettings.default.required.isEmpty)
    }

    func testUncheckingAddsExclusionAndCheckingRemovesIt() {
        var required: [String] = []
        var excluded: [String] = []
        WeFilters.toggled("Anime", checked: false, required: &required, excluded: &excluded)
        XCTAssertEqual(excluded, ["Anime"])
        WeFilters.toggled("Anime", checked: true, required: &required, excluded: &excluded)
        XCTAssertTrue(excluded.isEmpty)
    }

    func testTogglingNeverAddsRequired() {
        var required: [String] = ["Game"]
        var excluded: [String] = []
        WeFilters.toggled("Game", checked: false, required: &required, excluded: &excluded)
        XCTAssertTrue(required.isEmpty)
        XCTAssertEqual(excluded, ["Game"])
    }

    func testFullyExcludedGroupIsDropped() {
        let allGenres = WeFilters.genres
        let result = WeFilters.wireExcluded(required: [], excluded: allGenres)
        XCTAssertFalse(result.contains("Abstract"))
        XCTAssertEqual(result, ["Unspecified"])
    }

    func testPartiallyExcludedGroupSurvives() {
        let allRatings = WeFilters.ratings
        let result = WeFilters.wireExcluded(required: [], excluded: allRatings.filter { $0 != "Everyone" })
        XCTAssertEqual(Set(result), Set(["Questionable", "Mature"]))
    }

    func testSetAllWorksOnResolutionGroup() {
        var required: [String] = []
        var excluded: [String] = []
        let group = WeFilters.resolutionGroups[0].values
        WeFilters.setAll(in: group, checked: false, required: &required, excluded: &excluded)
        XCTAssertEqual(Set(excluded), Set(group))
        XCTAssertEqual(WeFilters.selectionCount(in: group, required: required, excluded: excluded), 0)
    }

    func testNormalizedDropsUnknownTagsAndAliases() {
        var settings = FilterSettings()
        settings.required = ["Animals", "NotARealTag", "Anime", "Anime"]
        settings.excluded = ["Anime"]
        let normalized = settings.normalized()
        // `Anime` is excluded, so it must not survive as a requirement;
        // `Animals` becomes `Animal`; unknown tags are dropped; duplicates collapse.
        XCTAssertEqual(normalized.required, ["Animal"])
        XCTAssertTrue(normalized.excluded.contains("Anime"))
    }

    func testNormalizedKeepsRequiredWhenNotExcluded() {
        var settings = FilterSettings()
        settings.required = ["Animals", "NotARealTag", "Anime", "Anime"]
        settings.excluded = WeFilters.defaultExcluded
        let normalized = settings.normalized()
        XCTAssertEqual(normalized.required, ["Animal", "Anime"])
    }

    func testNormalizedClampsTextLength() {
        var settings = FilterSettings()
        settings.text = String(repeating: "a", count: 500)
        XCTAssertEqual(settings.normalized().text.count, 200)
    }

    func testQueryUsesWireExcluded() {
        var settings = FilterSettings()
        settings.excluded = WeFilters.genres
        let query = settings.makeQuery(page: 1)
        XCTAssertEqual(query.excluded, ["Unspecified"])
    }

    func testMigrationAliases() {
        XCTAssertEqual(WeFilters.migrateAlias("Animals"), "Animal")
        XCTAssertEqual(WeFilters.migrateAlias("Sci-Fi"), "Sci-fi")
        XCTAssertEqual(WeFilters.migrateAlias("720 x 1280"), "Portrait 720 x 1280")
    }
}