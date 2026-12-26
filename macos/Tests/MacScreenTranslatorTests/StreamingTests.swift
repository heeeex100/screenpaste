import AppKit
import XCTest
@testable import MacScreenTranslator

final class StreamingTests: XCTestCase {
    func testIncompleteAndRejectedEventsNeverProduceFinalText() throws {
        var stream = CompletionStream()
        try stream.consume(": keepalive")
        try stream.consume(#"data: {"choices":[{"delta":{"reasoning_content":"private"}}]}"#)
        XCTAssertEqual(stream.content, "")
        try stream.consume(#"data: {"choices":[{"delta":{"content":"一半"}}]}"#)
        XCTAssertThrowsError(try stream.finish())
        for line in ["data: {}", "data: invalid", #"data: {"choices":[{"finish_reason":"length"}]}"#,
                     #"data: {"choices":[{"finish_reason":"content_filter"}]}"#] {
            XCTAssertThrowsError(try stream.consume(line))
        }
        try stream.consume("data: [DONE]")
        XCTAssertThrowsError(try stream.finish())
    }

    @MainActor func testStreamingTransportAndJSONFallback() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StreamFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var updates: [String] = []
        for path in ["stream", "json"] {
            let request = URLRequest(url: URL(string: "https://example.invalid/" + path)!)
            let result = try await ChatCompletion.$progress.withValue({ updates.append($0) }) {
                try await ChatCompletion.send(request, session: session)
            }
            XCTAssertEqual(result, "你好")
        }
        XCTAssertEqual(updates.first, "你")
    }

    @MainActor func testPartialImageResultIsDiscardedOnCancel() async throws {
        let store = TranslationStore(apiKey: "mock", plugins: try pluginFixture(), imageRecognitionOperation: { _,_ in
            await ChatCompletion.progress?("secret<<<TRANS")
            await ChatCompletion.progress?("secret<<<TRANSLATION>>>第一句")
            try await Task.sleep(for: .seconds(5))
            return "secret<<<TRANSLATION>>>不应完成"
        })
        let context = try XCTUnwrap(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let reader = ImageTranslationSession(try XCTUnwrap(context.makeImage()), store: store)
        let task = reader.send(.init(store))
        for _ in 0..<100 where reader.partial.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(reader.partial, "第一句")
        reader.cancel()
        await task?.value
        XCTAssertNil(reader.result)
        XCTAssertEqual(reader.partial, "")
    }
}

private final class StreamFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let stream = request.url!.path == "/stream"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
            headerFields: ["Content-Type": stream ? "text/event-stream; charset=utf-8" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let content = stream ? """
        data: {"choices":[{"delta":{"content":"你"}}]}

        data: {"choices":[{"delta":{"content":"好"},"finish_reason":"stop"}]}

        data: [DONE]

        """ : #"{"choices":[{"message":{"content":"你好"}}]}"#
        for byte in content.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
