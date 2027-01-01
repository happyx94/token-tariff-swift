import Foundation

/// Token counts split into separately billed buckets. They add up; nothing is counted twice.
public struct TokenBuckets: Sendable, Equatable, Codable {
    /// Uncached input tokens.
    public internal(set) var input: Int
    /// Output tokens, not counting reasoning tokens.
    public internal(set) var output: Int
    public internal(set) var reasoning: Int
    public internal(set) var cacheRead: Int
    /// All cache writes, including the long-lived ones below.
    public internal(set) var cacheWrite: Int
    /// Part of `cacheWrite` written to the 1h cache (Anthropic, Bedrock).
    public internal(set) var cacheWrite1h: Int
    /// Part of `cacheWrite` written to OpenAI's 12h cache.
    public internal(set) var cacheWrite12h: Int
    /// Part of `input` that was audio.
    public internal(set) var inputAudio: Int
    /// Part of `output` that was audio.
    public internal(set) var outputAudio: Int

    /// Explicit buckets. Counts are clamped to `0...maxCount`, `cacheWrite` is raised to cover the long-lived writes,
    /// and the audio parts are clamped to `input` and `output`.
    public init(
        input: Int = 0, output: Int = 0, reasoning: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0,
        cacheWrite1h: Int = 0, cacheWrite12h: Int = 0, inputAudio: Int = 0, outputAudio: Int = 0
    ) {
        let c = Self.clamp
        self.input = c(input)
        self.output = c(output)
        self.reasoning = c(reasoning)
        self.cacheRead = c(cacheRead)
        self.cacheWrite = min(Self.maxCount, max(c(cacheWrite), c(cacheWrite1h) + c(cacheWrite12h)))
        let cacheWrite1h = c(cacheWrite1h), cacheWrite12h = c(cacheWrite12h)
        let inputAudio = c(inputAudio), outputAudio = c(outputAudio)
        self.cacheWrite1h = 0
        self.cacheWrite12h = 0
        self.inputAudio = 0
        self.outputAudio = 0
        setLong(oneHour: cacheWrite1h, twelveHours: cacheWrite12h)
        setAudio(input: inputAudio, output: outputAudio)
    }

    /// Reads a provider's usage object from JSON text. See ``init(usage:)``.
    public init(usageJSON data: Data) throws {
        self.init(usage: try RawJSON(data: data))
    }

    /// Reads a usage struct from another SDK by encoding it to JSON first. See ``init(usage:)``.
    public init(encoding usage: some Encodable) throws {
        self.init(usage: try RawJSON(encoding: usage))
    }

    /// Reads a provider's usage object.
    ///
    /// Supported: OpenAI chat completions (and most OpenAI-compatible APIs, DeepSeek, OpenRouter, xAI),
    /// OpenAI responses (also Alibaba DashScope), OpenAI Realtime `response.done` and token-billed transcription,
    /// Anthropic messages, Gemini `usageMetadata` (also the Live API) and Amazon Bedrock Converse.
    /// Each shape is unpacked with its own rules, so cached input and reasoning tokens are not billed twice.
    /// Anything else is read as explicit buckets (`input`, `output`, `cacheReads`, `cacheWrites`, `reasoningTokens`).
    public init(usage u: RawJSON) {
        self.init()
        func n(_ v: RawJSON?, _ key: String) -> Int? { v?.count(key).map(Self.clampInt) }

        // Amazon Bedrock Converse: inputTokens excludes cache reads and writes; cacheDetails splits writes by TTL.
        if u.has("cacheReadInputTokens", "cacheWriteInputTokens", "cacheDetails") || u.has("inputTokens", "outputTokens") {
            input = n(u, "inputTokens") ?? 0
            output = n(u, "outputTokens") ?? 0
            cacheRead = n(u, "cacheReadInputTokens") ?? 0
            var detailed = 0
            var w1h = 0
            for d in u["cacheDetails"]?.array ?? [] {
                let t = n(d, "inputTokens") ?? 0
                detailed = Self.add(detailed, t)
                if d["ttl"]?.string == "1h" { w1h = Self.add(w1h, t) }
            }
            cacheWrite = max(n(u, "cacheWriteInputTokens") ?? 0, detailed)
            setLong(oneHour: w1h, twelveHours: 0)
            return
        }

        // OpenAI chat completions (also DeepSeek, OpenRouter, xAI and most OpenAI-compatible APIs).
        if u.has("prompt_tokens", "completion_tokens") {
            let pd = u["prompt_tokens_details"]
            let cd = u["completion_tokens_details"]
            cacheRead = n(pd, "cached_tokens") ?? n(u, "prompt_cache_hit_tokens") ?? 0
            // Cache writes are part of prompt_tokens, apart from cached_tokens.
            // Alibaba names them cache_creation_input_tokens; Qwen4 sends the same count under both names.
            let wd = pd?["cache_write_tokens_details"]
            let w30m = n(wd, "ttl_30m_tokens") ?? 0
            let w12h = n(wd, "ttl_12h_tokens") ?? 0
            cacheWrite = max(n(pd, "cache_write_tokens") ?? n(pd, "cache_creation_input_tokens") ?? 0, Self.add(w30m, w12h))
            setLong(oneHour: 0, twelveHours: w12h)
            let prompt = n(u, "prompt_tokens") ?? 0
            input = max(0, prompt - cacheRead - cacheWrite)
            reasoning = n(cd, "reasoning_tokens") ?? 0
            let completion = n(u, "completion_tokens") ?? 0
            // xAI counts reasoning apart from completion_tokens, and total_tokens then adds up all three.
            let separate = n(u, "total_tokens") == Self.add(Self.add(prompt, completion), reasoning)
            output = separate ? completion : max(0, completion - reasoning)
            let audioIn = n(pd, "audio_tokens") ?? 0
            // Mistral (Voxtral) counts input audio apart from prompt_tokens, and cached_tokens never holds audio.
            // prompt_audio_seconds is Mistral's own field; total_tokens adding up all three says the same.
            if audioIn > 0,
                u.has("prompt_audio_seconds") || n(u, "total_tokens") == Self.add(Self.add(prompt, completion), audioIn)
            {
                input = min(Self.maxCount, Self.add(input, audioIn))
                setAudio(input: audioIn, output: n(cd, "audio_tokens") ?? 0)
                return
            }
            // Chat usage doesn't say whether cached tokens were audio, so audio is taken as uncached.
            setAudio(input: audioIn, output: n(cd, "audio_tokens") ?? 0)
            return
        }

        // camelCase chat usage (OpenRouter's usage in some SDKs).
        if u.has("promptTokens", "completionTokens") {
            let pd = u["promptTokensDetails"]
            let cd = u["completionTokensDetails"]
            cacheRead = n(pd, "cachedTokens") ?? 0
            cacheWrite = n(pd, "cacheWriteTokens") ?? 0
            input = max(0, (n(u, "promptTokens") ?? 0) - cacheRead - cacheWrite)
            reasoning = n(cd, "reasoningTokens") ?? 0
            output = max(0, (n(u, "completionTokens") ?? 0) - reasoning)
            setAudio(input: n(pd, "audioTokens") ?? 0, output: n(cd, "audioTokens") ?? 0)
            return
        }

        // OpenAI Realtime and token-billed transcription: input_tokens includes cached, text and audio tokens.
        if u.has("input_token_details", "output_token_details") {
            let inD = u["input_token_details"]
            let outD = u["output_token_details"]
            cacheRead = n(inD, "cached_tokens") ?? 0
            input = max(0, (n(u, "input_tokens") ?? 0) - cacheRead)
            output = n(u, "output_tokens") ?? 0
            let audioIn = max(0, (n(inD, "audio_tokens") ?? 0) - (n(inD?["cached_tokens_details"], "audio_tokens") ?? 0))
            setAudio(input: audioIn, output: n(outD, "audio_tokens") ?? 0)
            return
        }

        // OpenAI responses: input_tokens includes cache reads and writes, output_tokens includes reasoning.
        // Alibaba's DashScope API counts the same way, but puts the cache counts in prompt_tokens_details.
        // Anthropic usage can carry output_tokens_details too, and prompt_tokens_details on Alibaba's
        // Anthropic-compatible API, so its cache fields win.
        let anthropicCache = u.has("cache_creation_input_tokens", "cache_read_input_tokens", "cache_creation")
        if u.has("input_tokens_details") || (u.has("output_tokens_details", "prompt_tokens_details") && !anthropicCache) {
            let inD = u["input_tokens_details"]
            let pd = u["prompt_tokens_details"]
            let outD = u["output_tokens_details"]
            let wd = inD?["cache_write_tokens_details"]
            cacheRead = n(inD, "cached_tokens") ?? n(pd, "cached_tokens") ?? 0
            let w30m = n(wd, "ttl_30m_tokens") ?? 0
            let w12h = n(wd, "ttl_12h_tokens") ?? 0
            cacheWrite = max(n(inD, "cache_write_tokens") ?? n(pd, "cache_creation_input_tokens") ?? 0, Self.add(w30m, w12h))
            setLong(oneHour: 0, twelveHours: w12h)
            input = max(0, (n(u, "input_tokens") ?? 0) - cacheRead - cacheWrite)
            reasoning = n(outD, "reasoning_tokens") ?? 0
            output = max(0, (n(u, "output_tokens") ?? 0) - reasoning)
            return
        }

        // Anthropic messages: input_tokens excludes cache reads and writes.
        if u.has("input_tokens", "output_tokens") {
            input = n(u, "input_tokens") ?? 0
            output = n(u, "output_tokens") ?? 0
            cacheRead = n(u, "cache_read_input_tokens") ?? 0
            let cc = u["cache_creation"]
            let w5m = n(cc, "ephemeral_5m_input_tokens") ?? 0
            let w1h = n(cc, "ephemeral_1h_input_tokens") ?? 0
            cacheWrite = max(n(u, "cache_creation_input_tokens") ?? 0, Self.add(w5m, w1h))
            setLong(oneHour: w1h, twelveHours: 0)
            return
        }

        // Gemini: promptTokenCount includes cached content; tool-use prompt tokens and thoughts are
        // reported apart. The Live API names the output responseTokenCount.
        if u.has("promptTokenCount", "candidatesTokenCount", "responseTokenCount") {
            cacheRead = n(u, "cachedContentTokenCount") ?? 0
            input = Self.add(max(0, (n(u, "promptTokenCount") ?? 0) - cacheRead), n(u, "toolUsePromptTokenCount") ?? 0)
            output = n(u, "candidatesTokenCount") ?? n(u, "responseTokenCount") ?? 0
            reasoning = n(u, "thoughtsTokenCount") ?? 0
            let audioIn = Self.add(
                max(0, Self.modality(u["promptTokensDetails"], "AUDIO") - Self.modality(u["cacheTokensDetails"], "AUDIO")),
                Self.modality(u["toolUsePromptTokensDetails"], "AUDIO")
            )
            let audioOut = Self.modality(u["candidatesTokensDetails"] ?? u["responseTokensDetails"], "AUDIO")
            setAudio(input: audioIn, output: audioOut)
            return
        }

        // Explicit buckets.
        self = TokenBuckets(
            input: n(u, "input") ?? 0,
            output: n(u, "output") ?? 0,
            reasoning: n(u, "reasoningTokens") ?? n(u, "reasoning") ?? 0,
            cacheRead: n(u, "cacheReads") ?? n(u, "cacheRead") ?? 0,
            cacheWrite: n(u, "cacheWrites") ?? n(u, "cacheWrite") ?? 0,
            cacheWrite1h: n(u, "cacheWrites1h") ?? n(u, "cacheWrite1h") ?? 0,
            cacheWrite12h: n(u, "cacheWrites12h") ?? n(u, "cacheWrite12h") ?? 0,
            inputAudio: n(u, "inputAudio") ?? 0,
            outputAudio: n(u, "outputAudio") ?? 0
        )
    }

    /// Tokens that occupy the context window: input, cache reads and cache writes.
    public var promptTokens: Int { Self.add(Self.add(input, cacheRead), cacheWrite) }

    /// Every token: prompt tokens, output and reasoning.
    public var totalTokens: Int { Self.add(Self.add(promptTokens, output), reasoning) }

    /// Adds two usages bucket by bucket, for example the steps of a tool loop.
    public static func + (a: TokenBuckets, b: TokenBuckets) -> TokenBuckets {
        TokenBuckets(
            input: add(a.input, b.input), output: add(a.output, b.output), reasoning: add(a.reasoning, b.reasoning),
            cacheRead: add(a.cacheRead, b.cacheRead), cacheWrite: add(a.cacheWrite, b.cacheWrite),
            cacheWrite1h: add(a.cacheWrite1h, b.cacheWrite1h), cacheWrite12h: add(a.cacheWrite12h, b.cacheWrite12h),
            inputAudio: add(a.inputAudio, b.inputAudio), outputAudio: add(a.outputAudio, b.outputAudio)
        )
    }

    private mutating func setLong(oneHour: Int, twelveHours: Int) {
        cacheWrite1h = min(max(0, oneHour), cacheWrite)
        cacheWrite12h = min(max(0, twelveHours), cacheWrite - cacheWrite1h)
    }

    private mutating func setAudio(input audioIn: Int, output audioOut: Int) {
        inputAudio = min(max(0, audioIn), input)
        outputAudio = min(max(0, audioOut), output)
    }

    static func modality(_ details: RawJSON?, _ name: String) -> Int {
        var total = 0
        for d in details?.array ?? [] where d["modality"]?.string?.uppercased() == name {
            total = add(total, d.count("tokenCount").map(clampInt) ?? 0)
        }
        return total
    }

    /// Counts are clamped to this (about 10^15), so sums can't overflow.
    public static let maxCount = 1 << 50

    static func clamp(_ n: Int) -> Int { min(max(0, n), maxCount) }

    static func clampInt(_ d: Double) -> Int { d >= Double(maxCount) ? maxCount : Int(d) }

    static func add(_ a: Int, _ b: Int) -> Int { min(min(a, maxCount * 4) + min(b, maxCount * 4), maxCount * 4) }
}

extension TokenBuckets {
    /// Decodes buckets written by `encode(to:)`. Goes through ``init(input:output:reasoning:cacheRead:cacheWrite:cacheWrite1h:cacheWrite12h:inputAudio:outputAudio:)``,
    /// so the same clamping applies. Missing keys count as zero.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func n(_ k: CodingKeys) throws -> Int { try c.decodeIfPresent(Int.self, forKey: k) ?? 0 }
        self.init(
            input: try n(.input), output: try n(.output), reasoning: try n(.reasoning), cacheRead: try n(.cacheRead),
            cacheWrite: try n(.cacheWrite), cacheWrite1h: try n(.cacheWrite1h), cacheWrite12h: try n(.cacheWrite12h),
            inputAudio: try n(.inputAudio), outputAudio: try n(.outputAudio)
        )
    }
}
