import XCTest
@testable import SilentTypeApp

final class CameraTests: XCTestCase {
    func testPicksTheTallestViewThatIsNotUpright() {
        let macBook = [(640, 480), (1280, 720), (1760, 1328), (1328, 1760), (1552, 1552), (1920, 1080), (1080, 1920)]
        XCTAssertEqual(Camera.tallest(macBook.map { (width: $0.0, height: $0.1) }), 4)
        let phone = [(640, 480), (1280, 720), (1920, 1080), (1920, 1440)]
        XCTAssertEqual(Camera.tallest(phone.map { (width: $0.0, height: $0.1) }), 3)
        // Widescreen only: keep the preset.
        XCTAssertNil(Camera.tallest([(width: 1280, height: 720), (width: 1920, height: 1080)]))
        XCTAssertNil(Camera.tallest([]))
    }
}
