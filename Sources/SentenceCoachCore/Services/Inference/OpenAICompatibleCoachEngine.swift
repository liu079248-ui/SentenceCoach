import Foundation

@MainActor
public final class OpenAICompatibleCoachEngine {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func testConnection(config: OpenAICompatibleConfig) async -> (ok: Bool, message: String) {
        guard let chatURL = URL(string: config.endpointURL) else {
            return (false, "无效的 URL 地址")
        }
        // Try /v1/models sibling first
        let modelsURL: URL
        if config.endpointURL.hasSuffix("/chat/completions") {
            let base = String(config.endpointURL.dropLast("/chat/completions".count))
            modelsURL = URL(string: base + "/models") ?? chatURL
        } else {
            modelsURL = chatURL
        }

        var req = URLRequest(url: modelsURL, timeoutInterval: 4.0)
        req.httpMethod = "GET"
        if !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                return (true, "连接成功 (\(config.modelName))")
            }
            return (false, "服务端返回非 200 状态")
        } catch {
            return (false, "无法连接本地端点：\(error.localizedDescription)")
        }
    }

    func generateText(instructions: String, input: String, config: OpenAICompatibleConfig) async throws -> String {
        try await chatComplete(config: config, system: instructions, user: input, maxTokens: 400)
    }

    public func generateVocabularyScaffold(
        config: OpenAICompatibleConfig,
        contextBefore: String,
        chineseWord: String,
        replaceRangeUTF16: NSRange
    ) async throws -> VocabularyScaffold {
        let start = Date()
        let systemPrompt = """
        You are an English writing coach for Chinese speakers.
        Return ONLY valid JSON matching:
        {"options":[{"phrase":"...","registerTag":"日常/Slack","collocationSlot":"...","exampleSentence":"..."}],"microTipZh":"..."}
        Provide 2 to 3 idiomatic English phrases (`phrase` must ONLY be the phrase replacing the Chinese word, not the full sentence). `microTipZh` <= 25 Chinese chars.
        """
        let userPrompt = "Context before Chinese word: \"\(contextBefore)\"\nChinese word: \"\(chineseWord)\""
        let raw = try await chatComplete(config: config, system: systemPrompt, user: userPrompt, maxTokens: 280)
        let latencyMs = Int(Date().timeIntervalSince(start) * 1000)

        return try LlamaGGUFCoachEngine.parseVocabularyJSON(
            raw,
            chineseWord: chineseWord,
            contextBefore: contextBefore,
            replaceRangeUTF16: replaceRangeUTF16,
            engineLabel: "OpenAI API · \(config.modelName)",
            latencyMs: latencyMs
        )
    }

    public func reviewSentence(
        config: OpenAICompatibleConfig,
        sentence: String,
        sentenceRangeUTF16: NSRange,
        diagnosticHints: [ChinglishDiagnosticMatch]
    ) async throws -> SentenceReview {
        let start = Date()
        let systemPrompt = """
        You are a concise English sentence coach for Chinese speakers.
        Return ONLY valid JSON matching:
        {"health":"natural|awkward|error","minimalFix":"...","nativeUpgrade":"...","reasonZh":"<=25 Chinese chars","errorTag":"不可数名词|介词搭配|及物动词多加介词|动宾搭配|比较级|非谓语搭配|副词修饰|时态语态|中式直译|地道自然"}
        """
        var userPrompt = "Sentence: \"\(sentence)\""
        if !diagnosticHints.isEmpty {
            let notes = diagnosticHints.map { "\($0.matchedText) -> \($0.replacementText) (\($0.errorTag))" }.joined(separator: "; ")
            userPrompt += "\nGrammar notes: \(notes)"
        }
        let raw = try await chatComplete(config: config, system: systemPrompt, user: userPrompt, maxTokens: 260)
        let latencyMs = Int(Date().timeIntervalSince(start) * 1000)

        return try LlamaGGUFCoachEngine.parseSentenceReviewJSON(
            raw,
            originalSentence: sentence,
            sentenceRangeUTF16: sentenceRangeUTF16,
            diagnosticHints: diagnosticHints,
            engineLabel: "OpenAI API · \(config.modelName)",
            latencyMs: latencyMs
        )
    }

    private struct ChatReq: Encodable {
        struct Msg: Encodable {
            let role: String
            let content: String
        }
        let model: String
        let messages: [Msg]
        let temperature: Double
        let max_tokens: Int
        let stream: Bool
    }

    private struct ChatResp: Decodable {
        struct Choice: Decodable {
            struct Msg: Decodable {
                let content: String?
            }
            let message: Msg
        }
        let choices: [Choice]
    }

    private func chatComplete(
        config: OpenAICompatibleConfig,
        system: String,
        user: String,
        maxTokens: Int
    ) async throws -> String {
        guard let url = URL(string: config.endpointURL) else {
            throw NSError(domain: "OpenAICompatibleCoachEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid endpoint URL"])
        }
        var request = URLRequest(url: url, timeoutInterval: 15.0)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let payload = ChatReq(
            model: config.modelName,
            messages: [
                .init(role: "system", content: system),
                .init(role: "user", content: user)
            ],
            temperature: 0.1,
            max_tokens: maxTokens,
            stream: false
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "OpenAICompatibleCoachEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "HTTP request failed"])
        }
        let decoded = try JSONDecoder().decode(ChatResp.self, from: data)
        guard let content = decoded.choices.first?.message.content, !content.isEmpty else {
            throw NSError(domain: "OpenAICompatibleCoachEngine", code: 3, userInfo: [NSLocalizedDescriptionKey: "Empty response content"])
        }
        return content
    }
}
