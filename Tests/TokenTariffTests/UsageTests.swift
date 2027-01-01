import Foundation
import XCTest

@testable import TokenTariff

final class UsageTests: XCTestCase {
    func buckets(_ json: String) throws -> TokenBuckets { try TokenBuckets(usageJSON: Data(json.utf8)) }

    func testOpenAIChat() throws {
        let b = try buckets(#"""
            {"prompt_tokens": 1000, "completion_tokens": 300, "total_tokens": 1300,
             "prompt_tokens_details": {"cached_tokens": 200, "audio_tokens": 0},
             "completion_tokens_details": {"reasoning_tokens": 100}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 800, output: 200, reasoning: 100, cacheRead: 200))
        XCTAssertEqual(b.promptTokens, 1000)
        XCTAssertEqual(b.totalTokens, 1300)
    }

    func testOpenAIChatCacheWritesAndAudio() throws {
        let b = try buckets(#"""
            {"prompt_tokens": 1000, "completion_tokens": 50,
             "prompt_tokens_details": {"cached_tokens": 100, "cache_write_tokens": 300,
               "cache_write_tokens_details": {"ttl_30m_tokens": 200, "ttl_12h_tokens": 100}, "audio_tokens": 900},
             "completion_tokens_details": {"audio_tokens": 40}}
            """#)
        XCTAssertEqual(b.input, 600)
        XCTAssertEqual(b.cacheWrite, 300)
        XCTAssertEqual(b.cacheWrite12h, 100)
        // Audio is capped at the uncached input.
        XCTAssertEqual(b.inputAudio, 600)
        XCTAssertEqual(b.outputAudio, 40)
    }

    func testMistralChatAudioApartFromPrompt() throws {
        // Mistral's UsageInfo: prompt_tokens does not count audio, prompt_tokens_details.audio_tokens does,
        // and cached_tokens never holds audio.
        let b = try buckets(#"""
            {"prompt_tokens": 50, "completion_tokens": 40, "total_tokens": 890, "prompt_audio_seconds": 60,
             "prompt_tokens_details": {"cached_tokens": 20, "audio_tokens": 800}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 830, output: 40, cacheRead: 20, inputAudio: 800))
    }

    func testMistralChatAudioSecondsAlone() throws {
        let b = try buckets(#"""
            {"prompt_tokens": 10, "completion_tokens": 5, "prompt_audio_seconds": 3,
             "prompt_tokens_details": {"audio_tokens": 40}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 50, output: 5, inputAudio: 40))
    }

    func testMistralChatTotalTokensAlone() throws {
        let b = try buckets(#"""
            {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 55, "prompt_tokens_details": {"audio_tokens": 40}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 50, output: 5, inputAudio: 40))
        // A text-only Mistral call is read as before.
        let text = try buckets(#"{"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15, "prompt_audio_seconds": null}"#)
        XCTAssertEqual(text, TokenBuckets(input: 10, output: 5))
    }

    func testDeepSeekCacheHit() throws {
        let b = try buckets(#"{"prompt_tokens": 500, "completion_tokens": 10, "prompt_cache_hit_tokens": 400}"#)
        XCTAssertEqual(b, TokenBuckets(input: 100, output: 10, cacheRead: 400))
    }

    func testXAIChatReasoningApartFromCompletion() throws {
        // Example response in xAI's API reference.
        let b = try buckets(#"""
            {"prompt_tokens": 32, "completion_tokens": 9, "total_tokens": 135,
             "prompt_tokens_details": {"text_tokens": 32, "audio_tokens": 0, "image_tokens": 0, "cached_tokens": 6},
             "completion_tokens_details": {"reasoning_tokens": 94, "audio_tokens": 0,
               "accepted_prediction_tokens": 0, "rejected_prediction_tokens": 0}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 26, output: 9, reasoning: 94, cacheRead: 6))
        XCTAssertEqual(b.totalTokens, 135)
        // Also when there is less reasoning than visible output.
        let long = #""prompt_tokens": 100, "completion_tokens": 500, "completion_tokens_details": {"reasoning_tokens": 200}"#
        XCTAssertEqual(try buckets("{\(long), \"total_tokens\": 800}"), TokenBuckets(input: 100, output: 500, reasoning: 200))
        // OpenAI's total_tokens is prompt plus completion, so its reasoning stays inside completion_tokens.
        XCTAssertEqual(try buckets("{\(long), \"total_tokens\": 600}"), TokenBuckets(input: 100, output: 300, reasoning: 200))
        // Without total_tokens, reasoning is taken as part of completion_tokens.
        XCTAssertEqual(try buckets("{\(long)}"), TokenBuckets(input: 100, output: 300, reasoning: 200))
        // No reasoning: both readings agree.
        XCTAssertEqual(
            try buckets(#"{"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15}"#),
            TokenBuckets(input: 10, output: 5)
        )
    }

    func testOpenAIResponses() throws {
        let b = try buckets(#"""
            {"input_tokens": 2000, "output_tokens": 500, "total_tokens": 2500,
             "input_tokens_details": {"cached_tokens": 1500}, "output_tokens_details": {"reasoning_tokens": 300}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 500, output: 200, reasoning: 300, cacheRead: 1500))
    }

    func testDashScopeCacheCountsInPromptTokensDetails() throws {
        // Example response in Alibaba's context cache docs.
        let image = try buckets(#"""
            {"input_tokens": 1062, "output_tokens": 23, "total_tokens": 1085,
             "input_tokens_details": {"text_tokens": 36, "image_tokens": 1026},
             "output_tokens_details": {"reasoning_tokens": 19}, "image_tokens": 1026,
             "prompt_tokens_details": {"cached_tokens": 1024}}
            """#)
        XCTAssertEqual(image, TokenBuckets(input: 38, output: 4, reasoning: 19, cacheRead: 1024))
        // The other details are optional. Input counts from the explicit cache example: a write, then a read.
        let text = #""input_tokens": 1808, "output_tokens": 3, "total_tokens": 1811"#
        XCTAssertEqual(
            try buckets("{\(text), \"prompt_tokens_details\": {\"cached_tokens\": 0, \"cache_creation_input_tokens\": 1779}}"),
            TokenBuckets(input: 29, output: 3, cacheWrite: 1779)
        )
        XCTAssertEqual(
            try buckets("{\(text), \"prompt_tokens_details\": {\"cached_tokens\": 1779, \"cache_creation_input_tokens\": 0}}"),
            TokenBuckets(input: 29, output: 3, cacheRead: 1779)
        )
        // Alibaba's Anthropic-compatible API repeats the reads there, and its input_tokens leaves them out.
        let anthropic = try buckets(#"""
            {"input_tokens": 38, "output_tokens": 37, "cache_creation_input_tokens": 0,
             "cache_read_input_tokens": 1024, "prompt_tokens_details": {"cached_tokens": 1024}}
            """#)
        XCTAssertEqual(anthropic, TokenBuckets(input: 38, output: 37, cacheRead: 1024))
    }

    func testAlibabaChatCacheCreationInputTokens() throws {
        // Input counts from the billing example in Alibaba's context cache docs: 1,722 read, 420 written, 24 neither.
        func usage(_ extra: String) throws -> TokenBuckets {
            try buckets("""
                {"prompt_tokens": 2166, "completion_tokens": 3, "total_tokens": 2169,
                 "prompt_tokens_details": {"cached_tokens": 1722, "cache_creation": {"ephemeral_5m_input_tokens": 420},
                   "cache_creation_input_tokens": 420, "cache_type": "ephemeral"\(extra)}}
                """)
        }
        let want = TokenBuckets(input: 24, output: 3, cacheRead: 1722, cacheWrite: 420)
        XCTAssertEqual(try usage(""), want)
        // Qwen4 repeats the same count as cache_write_tokens.
        XCTAssertEqual(try usage(#", "cache_write_tokens": 420"#), want)
        // cache_write_tokens wins when both are sent, so the writes are never counted twice.
        XCTAssertEqual(
            try usage(#", "cache_write_tokens": 400"#),
            TokenBuckets(input: 44, output: 3, cacheRead: 1722, cacheWrite: 400)
        )
    }

    func testOpenAIRealtime() throws {
        let b = try buckets(#"""
            {"total_tokens": 1500, "input_tokens": 1000, "output_tokens": 500,
             "input_token_details": {"text_tokens": 200, "audio_tokens": 800, "cached_tokens": 300,
               "cached_tokens_details": {"text_tokens": 100, "audio_tokens": 200}},
             "output_token_details": {"text_tokens": 100, "audio_tokens": 400}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 700, output: 500, cacheRead: 300, inputAudio: 600, outputAudio: 400))
    }

    func testAnthropic() throws {
        let b = try buckets(#"""
            {"input_tokens": 50, "output_tokens": 200, "cache_read_input_tokens": 5000,
             "cache_creation_input_tokens": 1000,
             "cache_creation": {"ephemeral_5m_input_tokens": 400, "ephemeral_1h_input_tokens": 600}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 50, output: 200, cacheRead: 5000, cacheWrite: 1000, cacheWrite1h: 600))
    }

    func testAnthropicWithOutputDetailsStaysAnthropic() throws {
        let b = try buckets(#"""
            {"input_tokens": 10, "output_tokens": 20, "cache_read_input_tokens": 30,
             "output_tokens_details": {"thinking_tokens": 5}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 10, output: 20, cacheRead: 30))
    }

    func testGemini() throws {
        let b = try buckets(#"""
            {"promptTokenCount": 1200, "candidatesTokenCount": 300, "thoughtsTokenCount": 100,
             "cachedContentTokenCount": 200, "toolUsePromptTokenCount": 50,
             "promptTokensDetails": [{"modality": "TEXT", "tokenCount": 400}, {"modality": "AUDIO", "tokenCount": 800}],
             "cacheTokensDetails": [{"modality": "AUDIO", "tokenCount": 150}],
             "candidatesTokensDetails": [{"modality": "audio", "tokenCount": 120}]}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 1050, output: 300, reasoning: 100, cacheRead: 200, inputAudio: 650, outputAudio: 120))
    }

    func testGeminiLive() throws {
        let b = try buckets(#"""
            {"promptTokenCount": 100, "responseTokenCount": 80,
             "responseTokensDetails": [{"modality": "AUDIO", "tokenCount": 70}]}
            """#)
        XCTAssertEqual(b.output, 80)
        XCTAssertEqual(b.outputAudio, 70)
    }

    func testBedrock() throws {
        let b = try buckets(#"""
            {"inputTokens": 30, "outputTokens": 40, "totalTokens": 3070, "cacheReadInputTokens": 2000,
             "cacheWriteInputTokens": 1000,
             "cacheDetails": [{"inputTokens": 700, "ttl": "5m"}, {"inputTokens": 300, "ttl": "1h"}]}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 30, output: 40, cacheRead: 2000, cacheWrite: 1000, cacheWrite1h: 300))
        XCTAssertEqual(try buckets(#"{"inputTokens": 5, "outputTokens": 6}"#), TokenBuckets(input: 5, output: 6))
    }

    func testCamelCaseChat() throws {
        let b = try buckets(#"""
            {"promptTokens": 100, "completionTokens": 50, "promptTokensDetails": {"cachedTokens": 40},
             "completionTokensDetails": {"reasoningTokens": 10}}
            """#)
        XCTAssertEqual(b, TokenBuckets(input: 60, output: 40, reasoning: 10, cacheRead: 40))
    }

    func testExplicitBuckets() throws {
        let b = try buckets(#"{"input": 10, "output": 20, "cacheReads": 30, "cacheWrites": 5, "cacheWrites1h": 9, "reasoningTokens": 2}"#)
        // The 1h part raises cacheWrite rather than going past it.
        XCTAssertEqual(b, TokenBuckets(input: 10, output: 20, reasoning: 2, cacheRead: 30, cacheWrite: 9, cacheWrite1h: 9))
    }

    func testClampsAndJunk() throws {
        XCTAssertEqual(try buckets(#"{"prompt_tokens": -5, "completion_tokens": "7"}"#), TokenBuckets())
        XCTAssertEqual(try buckets(#"{"input": 1e300}"#).input, TokenBuckets.maxCount)
        XCTAssertEqual(try buckets("[]"), TokenBuckets())
        let b = TokenBuckets(input: 5, output: 5, cacheWrite: 2, cacheWrite1h: 3, cacheWrite12h: 4, inputAudio: 9, outputAudio: -1)
        XCTAssertEqual(b.cacheWrite, 7)
        XCTAssertEqual(b.cacheWrite1h, 3)
        XCTAssertEqual(b.cacheWrite12h, 4)
        XCTAssertEqual(b.inputAudio, 5)
        XCTAssertEqual(b.outputAudio, 0)
        XCTAssertThrowsError(try buckets("{"))
    }

    func testNoOverflow() throws {
        let big = TokenBuckets(input: .max, output: .max, reasoning: .max, cacheRead: .max, cacheWrite: .max, cacheWrite1h: .max, cacheWrite12h: .max)
        XCTAssertEqual(big.input, TokenBuckets.maxCount)
        XCTAssertEqual(big.cacheWrite, TokenBuckets.maxCount)
        XCTAssertEqual(big.cacheWrite1h + big.cacheWrite12h, TokenBuckets.maxCount)
        XCTAssertGreaterThan(big.totalTokens, 0)
        var sum = big
        for _ in 0..<10 { sum = sum + big }
        XCTAssertEqual(sum.input, TokenBuckets.maxCount)
        XCTAssertNotNil(Pricing(input: 1, output: 1).cost(sum).totalUSD)
        let hostile = #"{"input":9000000000000000000,"cacheRead":9000000000000000000,"cacheWrite":-4,"cacheWrite1h":7}"#
        let d = try JSONDecoder().decode(TokenBuckets.self, from: Data(hostile.utf8))
        XCTAssertEqual(d.input, TokenBuckets.maxCount)
        XCTAssertEqual(d.cacheWrite, 7)
        XCTAssertEqual(d.promptTokens, 2 * TokenBuckets.maxCount + 7)
        let model = ModelInfo(provider: "p", model: "m", limits: ModelLimits(input: -5, output: 1))
        XCTAssertNil(model.remainingContext(d))
        let b = TokenBuckets(input: 3, output: 2, cacheRead: 1)
        XCTAssertEqual(try JSONDecoder().decode(TokenBuckets.self, from: JSONEncoder().encode(b)), b)
    }

    func testEncodableUsage() throws {
        struct ChatUsage: Encodable {
            let promptTokens: Int
            let completionTokens: Int
            enum CodingKeys: String, CodingKey {
                case promptTokens = "prompt_tokens"
                case completionTokens = "completion_tokens"
            }
        }
        XCTAssertEqual(try TokenBuckets(encoding: ChatUsage(promptTokens: 9, completionTokens: 3)), TokenBuckets(input: 9, output: 3))
    }

    func testSum() {
        let a = TokenBuckets(input: 1, output: 2, reasoning: 3, cacheRead: 4, cacheWrite: 5, cacheWrite1h: 1, inputAudio: 1)
        let b = TokenBuckets(input: 10, output: 20, cacheWrite: 5, cacheWrite12h: 2, outputAudio: 3)
        XCTAssertEqual(
            a + b,
            TokenBuckets(input: 11, output: 22, reasoning: 3, cacheRead: 4, cacheWrite: 10, cacheWrite1h: 1, cacheWrite12h: 2, inputAudio: 1, outputAudio: 3)
        )
    }

    func testJSONRoundTrip() throws {
        let j = try RawJSON(data: Data(#"{"a":[1,true,null,"x"],"b":{"c":2.5}}"#.utf8))
        XCTAssertEqual(try RawJSON(encoding: j), j)
        XCTAssertEqual(j["b"]?["c"]?.number, 2.5)
        XCTAssertEqual(j["a"]?.array?.count, 4)
        XCTAssertNil(j["a"]?["x"])
    }
}
