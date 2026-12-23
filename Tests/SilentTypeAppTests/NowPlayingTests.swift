import XCTest
@testable import SilentTypeApp

final class NowPlayingTests: XCTestCase {
    func testReadsTheAnswer() {
        XCTAssertEqual(NowPlaying.decode(Data(#"{"playing":true,"app":"com.apple.Safari"}"#.utf8)), .init(playing: true, app: "com.apple.Safari"))
    }

    func testNoAnswerMeansNothingIsPlaying() {
        for text in ["", "{}", #"{"playing":true,"app":""}"#, "execution error"] { XCTAssertNil(NowPlaying.decode(Data(text.utf8))) }
    }
}
