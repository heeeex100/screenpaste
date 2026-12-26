import Foundation

/// 服务端的错误正文可能回显原文和密钥，只记录状态码和请求耗时。
enum ChatCompletion {
    static func send(_ request: URLRequest, image: Bool = false, session: URLSession = .shared) async throws -> String {
        try Task.checkCancellation()
        let start = Date()
        let data: Data
        let response: URLResponse
        do {
            if progress != nil { return try await read(request, image: image, session: session) }
            (data, response) = try await session.data(for: request)
        }
        catch let error as TranslationError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch {
            try Task.checkCancellation()
            let code = (error as? URLError)?.code
            if code == .cancelled { throw CancellationError() }
            AppLogger.shared.error("模型服务网络错误：\((error as NSError).code)")
            switch code {
            case .timedOut: throw TranslationError.message("服务请求超时，请重试。")
            case .notConnectedToInternet: throw TranslationError.message("网络已断开，请联网后重试。")
            case .networkConnectionLost where image:
                throw TranslationError.message("上传连接中断（-1005），未收到翻译结果。请检查网络或代理，或缩小截图范围后重试。")
            default: throw TranslationError.message("无法连接或读取服务，请检查网络后重试。")
            }
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw TranslationError.message("服务响应无效。") }
        AppLogger.shared.info("模型服务响应：HTTP \(http.statusCode)，\(data.count) bytes，耗时 \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        return try parse(data, status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"), image: image)
    }

    static func parse(_ data: Data, status: Int, retryAfter: String? = nil, image: Bool = false) throws -> String {
        guard (200..<300).contains(status) else {
            let message: String
            switch status {
            case 401: message = "服务拒绝了密钥（HTTP 401）。请在「模型服务」核对服务商和 API Key。"
            case 402: message = "服务余额不足，请检查账户。"
            case 403: message = "服务拒绝访问，请检查账户权限。"
            case 408, 504: message = "服务请求超时，请重试。"
            case 413: message = image ? "图片超过上传限制，请缩小截图范围后重试。" : "原文过长，请分段重试。"
            case 429:
                if let seconds = Int(retryAfter ?? ""), seconds > 0 {
                    message = "服务达到频率或用量限制，请在 \(seconds) 秒后重试。"
                } else { message = "服务达到频率或用量限制，请稍后重试。" }
            case 550: message = "服务或网关拒绝了请求（HTTP 550）。请检查服务地址和代理设置。"
            case 400, 404, 422:
                message = image ? "请检查接口地址、模型名称及图片输入支持。" : "请检查模型名称和服务设置。"
            default: message = "服务暂时无法处理请求（HTTP \(status)），请稍后重试。"
            }
            throw TranslationError.message(message)
        }

        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              json["error"] == nil, let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else { throw TranslationError.message("服务返回了无法读取的结果。") }
        if first["finish_reason"] as? String == "length" {
            throw TranslationError.message("模型输出超过长度限制，请缩短输入后重试。")
        }
        guard first["finish_reason"] == nil || first["finish_reason"] is NSNull || first["finish_reason"] as? String == "stop",
              let message = first["message"] as? [String: Any], let text = message["content"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.message("服务没有返回完整结果，请重试。")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
