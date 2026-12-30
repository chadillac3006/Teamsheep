import XCTest
@testable import Teamsheep

final class AboutTests: XCTestCase {
    func testThisVersionsPartOfTheChangelog() {
        let log = """
        # Changelog

        ## v0.3.0-test8
        - Not yet: later.

        ## v0.3.0-test7
        It was looked at [again](https://example.com), all of it.

        Streams
        - Fixed: `x` stayed **black**.
        - New: see [the guide](https://example.com/a_(b).

        ## v0.3.0-test6
        - Older.
        """
        XCTAssertEqual(WhatsNew.lines(of: "v0.3.0-test7", in: log).prefix(3), [
            .text("It was looked at again, all of it."), .heading("Streams"), .change("Fixed: x stayed black."),
        ])
        XCTAssertEqual(WhatsNew.lines(of: "v0.3.0-test7", in: log).count, 4)
        XCTAssertEqual(WhatsNew.lines(of: "v0.3.0-test8", in: log), [.change("Not yet: later.")])
        XCTAssertEqual(WhatsNew.lines(of: "v0.3.0-test", in: log), [])
        XCTAssertEqual(WhatsNew.lines(of: "", in: log), [])
    }

    /// The build puts both files in the app, and the changelog knows the version that is built.
    func testTheAppHasItsChangelogAndLicence() {
        XCTAssertFalse(WhatsNew.installed.isEmpty, "nothing about \(UpdateCheck.ownTag) in the changelog")
        XCTAssertTrue(WhatsNew.file("LICENSE", nil).contains("GNU GENERAL PUBLIC LICENSE"))
    }
}
