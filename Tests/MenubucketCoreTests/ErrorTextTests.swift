import XCTest
@testable import MenubucketCore

final class ErrorTextTests: XCTestCase {
    func testAFailedRequestKeepsItsCodeAndHostButNotItsAddress() throws {
        let url = try XCTUnwrap(URL(string: "https://user:pw@api.example.com/feed?apikey=SECRET"))
        let error = URLError(.cannotConnectToHost, userInfo: [
            NSURLErrorFailingURLErrorKey: url,
            NSURLErrorFailingURLStringErrorKey: url.absoluteString,
            NSLocalizedDescriptionKey: "서버에 연결할 수 없습니다.",
        ])
        XCTAssertTrue(String(describing: error).contains("SECRET"), "what the plain description would store")
        XCTAssertEqual(ErrorText.message(for: error),
                       "서버에 연결할 수 없습니다. (api.example.com, NSURLErrorDomain -1004)")
    }

    func testAFileErrorKeepsItsCode() {
        XCTAssertThrowsError(try Data(contentsOf: URL(fileURLWithPath: "/nonexistent/a.json"))) {
            XCTAssertTrue(ErrorText.message(for: $0).hasSuffix("(NSCocoaErrorDomain 260)"), ErrorText.message(for: $0))
        }
    }

    func testInvalidJSONSaysWhere() {
        XCTAssertThrowsError(try JSONSerialization.jsonObject(with: Data("{\"a\": <}".utf8))) {
            let text = ErrorText.message(for: $0)
            XCTAssertTrue(text.contains("line 1"), text)
            XCTAssertTrue(text.hasSuffix("(NSCocoaErrorDomain 3840)"), text)
        }
    }

    func testBarShelfsOwnErrorsAreLeftAlone() {
        XCTAssertEqual(ErrorText.message(for: FileSource.FileSourceError.notADirectory("/x")), "not a directory: /x")
        enum Plain: Error { case broken }
        XCTAssertEqual(ErrorText.message(for: Plain.broken), "broken")
    }
}
