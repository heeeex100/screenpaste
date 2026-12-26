import Foundation

/// Accept only a completed choice. A broken stream must never become a saved translation.
struct CompletionStream {
    private(set) var content = ""
    private var stopped = false
    private(set) var done = false

    mutating func consume(_ line: String) throws {
        guard line.hasPrefix("data:") else { return }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { done = true; return }
        guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              json["error"] == nil, let choices = json["choices"] as? [[String: Any]] else {
            throw TranslationError.message("无法读取流式回复，请重试。")
        }
        guard let first = choices.first else { return } // usage-only event
        if let reason = first["finish_reason"] as? String {
            if reason == "length" { throw TranslationError.message("模型输出超过长度限制，请缩短输入后重试。") }
            guard reason == "stop" else { throw TranslationError.message("服务没有返回完整结果，请重试。") }
            stopped = true
        }
        if let delta = first["delta"] as? [String: Any], let text = delta["content"] as? String {
            content += text
        }
    }

    func finish() throws -> String {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard stopped, done, !text.isEmpty else {
            throw TranslationError.message("回复未完整接收，请重试。")
        }
        return text
    }
}

extension ChatCompletion {
    // Scope updates to one request, including when several image readers are open.
    @TaskLocal static var progress: (@MainActor @Sendable (String) -> Void)?

    static func read(_ request: URLRequest, image: Bool, session: URLSession) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw TranslationError.message("服务响应无效。") }
        AppLogger.shared.info("翻译服务响应：HTTP \(http.statusCode)")
        guard (200..<300).contains(http.statusCode) else {
            return try parse(Data(), status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"), image: image)
        }
        // Some compatible gateways return one JSON body even for a streaming request.
        if http.mimeType != "text/event-stream" {
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            return try parse(data, status: http.statusCode, image: image)
        }
        var stream = CompletionStream()
        var next = ContinuousClock.now
        for try await line in bytes.lines {
            try Task.checkCancellation()
            try stream.consume(line)
            if stream.done { break }
            if !stream.content.isEmpty, ContinuousClock.now >= next {
                await progress?(stream.content)
                next = .now + .milliseconds(70)
            }
        }
        return try stream.finish()
    }
}
