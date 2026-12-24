using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Dodo.Providers;

internal static class ChatCompletion
{
    private static readonly Uri OpenAiEndpoint = new("https://api.openai.com/v1/chat/completions");
    private static readonly Uri DeepSeekEndpoint = new("https://api.deepseek.com/chat/completions");
    internal static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web);

    internal static Uri ResolveTranslationEndpoint(string provider) => provider switch
    {
        "OpenAI" => OpenAiEndpoint,
        "DeepSeek" => DeepSeekEndpoint,
        _ => throw new InvalidOperationException("请选择支持的翻译服务。")
    };

    internal static async Task<T> SendAsync<T>(HttpClient client, Uri endpoint, string model, string apiKey,
        object[] messages, DiagnosticStage stage, Guid? operationId, Func<string, T?> parse,
        CancellationToken cancellationToken) where T : class
    {
        long start = Stopwatch.GetTimestamp();
        int status = 0;
        DiagnosticOutcome outcome = DiagnosticOutcome.Failed;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        deadline.CancelAfter(TimeSpan.FromSeconds(45));
        try
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (string.IsNullOrWhiteSpace(model))
                throw new InvalidOperationException("请填写服务模型。");
            if (string.IsNullOrEmpty(apiKey) || apiKey.Any(character => character < '!' || character > '~'))
                throw new InvalidOperationException("请输入有效的 API Key。");

            using var request = new HttpRequestMessage(HttpMethod.Post, endpoint);
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", apiKey);
            request.Content = JsonContent.Create(new { model, stream = false, messages });
            using HttpResponseMessage response = await client.SendAsync(request,
                HttpCompletionOption.ResponseHeadersRead, deadline.Token).ConfigureAwait(false);
            status = (int)response.StatusCode;
            deadline.Token.ThrowIfCancellationRequested();
            if (!response.IsSuccessStatusCode)
            {
                outcome = DiagnosticOutcome.HttpError;
                throw new InvalidOperationException(GetErrorMessage(response));
            }

            await using Stream body = await response.Content.ReadAsStreamAsync(deadline.Token).ConfigureAwait(false);
            Completion? completion = await JsonSerializer.DeserializeAsync<Completion>(
                body, JsonOptions, deadline.Token).ConfigureAwait(false);
            deadline.Token.ThrowIfCancellationRequested();
            Choice? choice = completion?.Choices?.FirstOrDefault();
            outcome = DiagnosticOutcome.InvalidResponse;
            if (choice?.FinishReason == "length")
                throw new InvalidOperationException(stage == DiagnosticStage.Translation
                    ? "译文超过模型输出长度，请缩短原文后重试。"
                    : "模型输出未完成，请缩短输入后重试。");
            if (choice?.FinishReason is not (null or "stop") || choice?.Message?.Content is not string content ||
                parse(content) is not T result)
                throw new InvalidOperationException(stage == DiagnosticStage.Translation
                    ? "翻译服务没有返回完整译文。"
                    : "服务没有返回完整结果。");
            deadline.Token.ThrowIfCancellationRequested();
            outcome = DiagnosticOutcome.Success;
            return result;
        }
        catch (Exception error) when (error is OperationCanceledException or HttpRequestException or IOException or JsonException)
        {
            if (cancellationToken.IsCancellationRequested)
            {
                outcome = DiagnosticOutcome.Cancelled;
                cancellationToken.ThrowIfCancellationRequested();
            }
            if (error is OperationCanceledException || deadline.IsCancellationRequested)
            {
                outcome = DiagnosticOutcome.Timeout;
                throw new TimeoutException("服务请求超时，请重试。");
            }
            if (error is JsonException)
            {
                outcome = DiagnosticOutcome.InvalidResponse;
                throw new InvalidOperationException("服务返回了无法读取的结果。");
            }
            outcome = DiagnosticOutcome.NetworkError;
            throw new InvalidOperationException("无法连接或读取服务，请检查网络后重试。");
        }
        finally
        {
            DiagnosticLog.Record(operationId ?? Guid.NewGuid(), stage,
                (long)Stopwatch.GetElapsedTime(start).TotalMilliseconds, status, outcome);
        }
    }

    private static string GetErrorMessage(HttpResponseMessage response) => response.StatusCode switch
    {
        HttpStatusCode.RequestTimeout or HttpStatusCode.GatewayTimeout => "服务请求超时，请重试。",
        HttpStatusCode.BadRequest or HttpStatusCode.NotFound or HttpStatusCode.UnprocessableEntity => "服务拒绝了请求，请检查地址和模型设置。",
        HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden => "服务认证失败，请检查 API Key 和访问权限。",
        HttpStatusCode.PaymentRequired => "服务余额不足，请检查账户。",
        HttpStatusCode.TooManyRequests => RetryMessage(response.Headers.RetryAfter),
        _ => "服务暂时无法处理请求，请稍后重试。"
    };

    private static string RetryMessage(RetryConditionHeaderValue? retry)
    {
        TimeSpan? delay = retry?.Delta ?? (retry?.Date - DateTimeOffset.UtcNow);
        return delay is { } value && value > TimeSpan.Zero
            ? $"服务达到频率或用量限制，请在 {Math.Ceiling(value.TotalSeconds):0} 秒后重试。"
            : "服务达到频率或用量限制，请稍后重试。";
    }

    private sealed record Completion(Choice?[]? Choices);
    private sealed record Choice(Message? Message, [property: JsonPropertyName("finish_reason")] string? FinishReason);
    private sealed record Message(string? Content);
}
