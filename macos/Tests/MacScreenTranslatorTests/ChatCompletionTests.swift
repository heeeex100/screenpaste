import XCTest
@testable import MacScreenTranslator

final class ChatCompletionTests: XCTestCase {
    func testErrorsNeverEchoProviderContent() {
        let body = Data(#"{"error":{"message":"private-fixture"}}"#.utf8)
        for status in [200, 400, 401, 402, 403, 408, 413, 418, 429, 500, 504, 550] {
            for image in [true, false] {
                XCTAssertThrowsError(try ChatCompletion.parse(body, status: status, retryAfter: "17", image: image)) { error in
                    let message = error.localizedDescription
                    XCTAssertFalse(message.contains("private-fixture"))
                    if status == 429 { XCTAssertTrue(message.contains("17 秒")) }
                    if status == 408 || status == 504 { XCTAssertTrue(message.contains("超时")) }
                }
            }
        }
    }

    func testRejectsPartialOrFilteredResults() throws {
        for reason in ["length", "content_filter", "tool_calls"] {
            let body = Data(#"{"choices":[{"finish_reason":"\#(reason)","message":{"content":"partial"}}]}"#.utf8)
            XCTAssertThrowsError(try ChatCompletion.parse(body, status: 200))
        }
        let body = Data(#"{"choices":[{"finish_reason":"stop","message":{"content":" 译文 "}}]}"#.utf8)
        XCTAssertEqual(try ChatCompletion.parse(body, status: 200), "译文")
    }

    func testTimeoutOfflineAndCancellationStayDistinct() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TransportFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for (path, expected) in [("timeout","超时"), ("offline","联网"), ("cancel","")] {
            do {
                _ = try await ChatCompletion.send(URLRequest(url: URL(string: "https://test.invalid/" + path)!), session: session)
                XCTFail("Unexpected success")
            } catch {
                if path == "cancel" { XCTAssertTrue(error is CancellationError) }
                else { XCTAssertTrue(error.localizedDescription.contains(expected)) }
            }
        }
    }

    @MainActor
    func testQueuedNoteCancelledBeforeDispatch() async {
        let notes = LearningNoteTask()
        let task = notes.start(operation: {
            XCTFail("Cancelled notes must not start")
            throw CancellationError()
        }, completion: { _ in XCTFail("Cancelled notes must not finish") })
        notes.cancel()
        await task.value
    }
}

private final class TransportFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let code: URLError.Code
        switch request.url?.lastPathComponent {
        case "timeout": code = .timedOut
        case "offline": code = .notConnectedToInternet
        default: code = .cancelled
        }
        client?.urlProtocol(self, didFailWithError: URLError(code))
    }
    override func stopLoading() {}
}
