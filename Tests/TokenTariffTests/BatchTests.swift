import Foundation
import XCTest

@testable import TokenTariff

final class BatchTests: XCTestCase {
    let million = 1_000_000

    // Fixed prices so the math doesn't move with the fixture.
    let catalog = Catalog(models: [
        ModelInfo(
            provider: "openai", model: "gpt-x",
            pricing: Pricing(
                input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5,
                tiers: [PriceTier(above: 5_000_000, input: 4, output: 15, cacheRead: 0.2, cacheWrite: 5)]),
            modes: ["flex": ModelMode(serviceTier: "flex", pricing: Pricing(input: 1, output: 5, cacheRead: 0.05))]),
        ModelInfo(
            provider: "anthropic", model: "claude-x",
            pricing: Pricing(input: 4, output: 20, cacheRead: 0.2, cacheWrite: 5),
            modes: ["fast": ModelMode(pricing: Pricing(input: 8, output: 40, cacheRead: 0.4, cacheWrite: 10))]),
        ModelInfo(
            provider: "google", model: "gemini-x",
            pricing: Pricing(input: 1.5, output: 7.5, cacheRead: 0.075, inputAudio: 3)),
        ModelInfo(provider: "acme", model: "plain", pricing: Pricing(input: 1, output: 2)),
        ModelInfo(provider: "openai", model: "unpriced"),
        // Listed so ids naming them resolve, but neither lists gpt-x or claude-x.
        ModelInfo(provider: "azure", model: "other", pricing: Pricing(input: 1, output: 1)),
        ModelInfo(provider: "amazon-bedrock", model: "other", pricing: Pricing(input: 1, output: 1)),
    ])

    func close(_ a: Double?, _ b: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nil, want \(b)", file: file, line: line) }
        XCTAssertEqual(a, b, accuracy: 1e-9, file: file, line: line)
    }

    func testOpenAIEveryPriceHalved() throws {
        let usage = TokenBuckets(input: million, output: million, cacheRead: million, cacheWrite: million)
        let c = try XCTUnwrap(catalog.cost(model: "openai:gpt-x", usage: usage, batch: true))
        close(c.inputUSD, 1)
        close(c.outputUSD, 5)
        close(c.cacheReadUSD, 0.05)
        close(c.cacheWriteUSD, 1.25)
        close(c.totalUSD, 7.3)
        XCTAssertEqual(c.batch, true)
        XCTAssertNil(c.mode)
    }

    func testLongContextTierHalved() throws {
        let c = try XCTUnwrap(catalog.cost(model: "openai:gpt-x", usage: TokenBuckets(input: 6_000_000), batch: true))
        close(c.inputUSD, 6 * 4 * 0.5)
    }

    func testAnthropicHalvedWith1hWrites() throws {
        let usage = TokenBuckets(input: million, output: million, cacheRead: million, cacheWrite: 2 * million, cacheWrite1h: million)
        let list = try XCTUnwrap(catalog.cost(model: "anthropic:claude-x", usage: usage))
        let c = try XCTUnwrap(catalog.cost(model: "anthropic:claude-x", usage: usage, batch: true))
        close(c.cacheWriteUSD, try XCTUnwrap(list.cacheWriteUSD) / 2)
        close(c.cacheReadUSD, 0.1)
        close(c.totalUSD, try XCTUnwrap(list.totalUSD) / 2)
    }

    func testGoogleHalvedCacheHitsToo() throws {
        let usage = TokenBuckets(input: million, output: million, cacheRead: million)
        let c = try XCTUnwrap(catalog.cost(model: "google:gemini-x", usage: usage, batch: true))
        close(c.inputUSD, 0.75)
        close(c.outputUSD, 3.75)
        close(c.cacheReadUSD, 0.0375)
        close(c.totalUSD, 0.75 + 3.75 + 0.0375)
    }

    func testGeminiCacheReadsKeepStandardPriceWhereDiscountsDontStack() throws {
        // Google's pricing page lists the batch cache price "Same as Standard" for these, and Gemini 2.x cache hits
        // take precedence over the batch discount. Input and output are still halved.
        let pricing = Pricing(
            input: 2, output: 12, cacheRead: 0.2,
            tiers: [PriceTier(above: 3_000_000, input: 4, output: 18, cacheRead: 0.4)])
        let ids = [
            "gemini-3.1-pro-preview", "gemini-3.1-pro-preview-customtools", "gemini-3-flash-preview",
            "gemini-pro-latest", "gemini-2.5-flash-lite", "gemini-2.5-pro", "gemini-2.0-flash",
        ]
        let c = Catalog(models: ids.map { ModelInfo(provider: "google", model: $0, pricing: pricing) })
        for id in ids {
            let usage = TokenBuckets(input: million, output: million, cacheRead: million)
            let r = try XCTUnwrap(c.cost(model: "google:\(id)", usage: usage, batch: true), id)
            close(r.inputUSD, 1)
            close(r.outputUSD, 6)
            close(r.cacheReadUSD, 0.2)
            close(r.totalUSD, 7.2)
            XCTAssertEqual(r.batch, true, id)
        }
        // Matched without regard to case or a models/ prefix.
        for model in ["Gemini-2.5-Flash", "models/gemini-3-flash-preview"] {
            let m = ModelInfo(provider: "google", model: model, pricing: pricing)
            close(m.cost(TokenBuckets(cacheRead: million), batch: true)?.cacheReadUSD, 0.2)
        }
        // The long-context cache price isn't halved either.
        let big = try XCTUnwrap(
            c.cost(
                model: "google:gemini-3.1-pro-preview", usage: TokenBuckets(input: 3 * million, cacheRead: million),
                batch: true))
        close(big.cacheReadUSD, 0.4)
        close(big.inputUSD, 6)
    }

    func testGeminiWithNoCachePriceHalvesCacheReadsLikeInput() throws {
        let m = ModelInfo(provider: "google", model: "gemini-2.5-flash-image", pricing: Pricing(input: 0.3, output: 2.5))
        let c = try XCTUnwrap(m.cost(TokenBuckets(input: million, cacheRead: million), batch: true))
        close(c.inputUSD, 0.15)
        close(c.cacheReadUSD, 0.15)
    }

    func testGemini3AndLaterHalveCacheReads() throws {
        let pricing = Pricing(input: 1.5, output: 7.5, cacheRead: 0.15)
        let models = [
            ModelInfo(provider: "google", model: "gemini-3.8-flash", pricing: pricing),
            ModelInfo(provider: "google", model: "gemini-4-hydrogen", pricing: pricing),
            ModelInfo(provider: "google", model: "gemini-3.1-flash-lite", pricing: pricing),
            ModelInfo(provider: "google", model: "gemini-20-flash", pricing: pricing),
            ModelInfo(provider: "openai", model: "gemini-2.5-pro", pricing: pricing),
        ]
        for m in models {
            close(m.cost(TokenBuckets(cacheRead: million), batch: true)?.cacheReadUSD, 0.075)
        }
        close(models[0].cost(TokenBuckets(cacheRead: million))?.cacheReadUSD, 0.15)
    }

    func testGoogleAudioHalved() throws {
        let usage = TokenBuckets(input: 1000, inputAudio: 500)
        let list = try XCTUnwrap(catalog.cost(model: "google:gemini-x", usage: usage))
        let c = try XCTUnwrap(catalog.cost(model: "google:gemini-x", usage: usage, batch: true))
        close(c.inputAudioUSD, try XCTUnwrap(list.inputAudioUSD) / 2)
        close(c.inputUSD, try XCTUnwrap(list.inputUSD) / 2)
    }

    func testProviderWithNoFactorGivesNoTotal() {
        XCTAssertEqual(catalog.cost(model: "acme:plain", usage: TokenBuckets(input: million), batch: true), Cost(batch: true))
    }

    func testBatchWithModeGivesNoTotal() {
        let usage = TokenBuckets(input: million)
        XCTAssertEqual(
            catalog.cost(model: "anthropic:claude-x", usage: usage, mode: "fast", batch: true), Cost(mode: "fast", batch: true))
        XCTAssertEqual(
            catalog.cost(model: "openai:gpt-x", usage: usage, serviceTier: "flex", batch: true), Cost(mode: "flex", batch: true))
    }

    func testBatchWithUnlistedModeOrTierFailsClosed() {
        let usage = TokenBuckets(input: million)
        XCTAssertEqual(catalog.cost(model: "google:gemini-x", usage: usage, mode: "fast", batch: true), Cost(batch: true))
        XCTAssertEqual(
            catalog.cost(model: "google:gemini-x", usage: usage, serviceTier: "priority", batch: true), Cost(batch: true))
    }

    func testModeOnlyModelOnUnknownProviderFailsClosed() {
        let m = ModelInfo(provider: "acme", model: "modal", modes: ["fast": ModelMode(pricing: Pricing(input: 3, output: 3))])
        XCTAssertEqual(m.cost(TokenBuckets(input: million), mode: "fast", batch: true), Cost(mode: "fast", batch: true))
    }

    func testDefaultTierIsPriced() {
        for tier in ["default", "auto", " Standard ", "on_demand", ""] {
            close(catalog.cost(model: "openai:gpt-x", usage: TokenBuckets(input: million), serviceTier: tier, batch: true)?.totalUSD, 1)
        }
    }

    func testNoBatchAndUnpricedBehaveAsBefore() throws {
        let c = try XCTUnwrap(catalog.cost(model: "openai:gpt-x", usage: TokenBuckets(input: million), batch: false))
        close(c.totalUSD, 2)
        XCTAssertNil(c.batch)
        XCTAssertNil(catalog.cost(model: "nope:none", usage: TokenBuckets(input: million), batch: true))
        XCTAssertNil(catalog.cost(model: "openai:unpriced", usage: TokenBuckets(input: million), batch: true))
    }

    func testFactors() {
        XCTAssertEqual(ModelInfo.batchFactors.keys.sorted(), ["anthropic", "google", "groq", "mistral", "openai", "scaleway"])
        for p in ["openai", "anthropic", "google", "mistral", "groq"] { XCTAssertEqual(ModelInfo.batchFactors[p], 0.5, p) }
        XCTAssertNil(ModelInfo.batchFactors["xai"])
    }

    func testEveryOtherPartHalved() throws {
        let usage = TokenBuckets(
            input: million, output: 2 * million, reasoning: million, cacheWrite: 2 * million, cacheWrite12h: million,
            outputAudio: million)
        let m = ModelInfo(
            provider: "openai", model: "voice",
            pricing: Pricing(input: 2, output: 8, cacheWrite: 2.5, reasoning: 12, outputAudio: 40))
        let list = try XCTUnwrap(m.cost(usage))
        let c = try XCTUnwrap(m.cost(usage, batch: true))
        close(c.reasoningUSD, try XCTUnwrap(list.reasoningUSD) / 2)
        close(c.cacheWriteUSD, try XCTUnwrap(list.cacheWriteUSD) / 2)
        close(c.outputAudioUSD, try XCTUnwrap(list.outputAudioUSD) / 2)
        close(c.outputUSD, try XCTUnwrap(list.outputUSD) / 2)
        close(c.totalUSD, try XCTUnwrap(list.totalUSD) / 2)
    }

    func testUnpricedModeOnProviderWithFactor() {
        let m = ModelInfo(provider: "openai", model: "m", pricing: Pricing(input: 1, output: 1), modes: ["pro": ModelMode()])
        XCTAssertEqual(m.cost(TokenBuckets(input: million), mode: "pro", batch: true), Cost(mode: "pro", batch: true))
    }

    func testModeSpellings() {
        let usage = TokenBuckets(input: million)
        XCTAssertEqual(
            catalog.cost(model: "anthropic:claude-x", usage: usage, mode: " FAST ", batch: true), Cost(mode: "fast", batch: true))
        close(catalog.cost(model: "anthropic:claude-x", usage: usage, mode: "", batch: true)?.totalUSD, 2)
        close(catalog.cost(model: "anthropic:claude-x", usage: usage, mode: "  ", batch: true)?.totalUSD, 2)
    }

    func testFallbackToFirstPartyIsNotBatchPriced() throws {
        let usage = TokenBuckets(input: million)
        // azure and bedrock don't list these models, so the lookup falls back to the first-party entry.
        XCTAssertEqual(catalog.model("azure:gpt-x")?.provider, "openai")
        XCTAssertEqual(catalog.cost(model: "azure:gpt-x", usage: usage, batch: true), Cost(batch: true))
        XCTAssertEqual(catalog.cost(model: "bedrock/claude-x", usage: usage, batch: true), Cost(batch: true))
        XCTAssertEqual(
            catalog.cost(model: "azure:gpt-x", usage: usage, serviceTier: "flex", batch: true), Cost(mode: "flex", batch: true))
        // Without batch the fallback still prices at the list price.
        close(catalog.cost(model: "azure:gpt-x", usage: usage)?.totalUSD, 2)
        // The provider's own id, bare ids and Gemini's models/ prefix are batch priced.
        for id in ["openai:gpt-x", "openai/gpt-x", "OpenAI:GPT-X", "gpt-x"] {
            close(catalog.cost(model: id, usage: usage, batch: true)?.totalUSD, 1)
        }
        let fixture = try Catalog(modelsDevJSON: fixtureData)
        let u = TokenBuckets(input: million)
        close(fixture.cost(model: "models/gemini-2.5-flash-lite", usage: u, batch: true)?.totalUSD, 0.05)
        close(fixture.cost(model: "gemini:gemini-2.5-flash-lite", usage: u, batch: true)?.totalUSD, 0.05)
        // A host that doesn't list the id falls back too.
        XCTAssertEqual(fixture.model("together:claude-haiku-4-5")?.provider, "anthropic")
        XCTAssertEqual(fixture.cost(model: "together:claude-haiku-4-5", usage: u, batch: true), Cost(batch: true))
        // Claude Haiku 4.5 on Vertex is halved: $1.10 regional list price, $0.55 in a batch.
        close(fixture.cost(model: "vertex-anthropic:claude-haiku-4-5@20251001", usage: u, batch: true)?.totalUSD, 0.55)
    }

    func testCostCodableWithBatch() throws {
        let c = try XCTUnwrap(catalog.cost(model: "openai:gpt-x", usage: TokenBuckets(input: million), batch: true))
        XCTAssertEqual(try JSONDecoder().decode(Cost.self, from: JSONEncoder().encode(c)), c)
        XCTAssertNil(try JSONDecoder().decode(Cost.self, from: Data(#"{"totalUSD":1}"#.utf8)).batch)
        let plain = String(decoding: try JSONEncoder().encode(Cost(totalUSD: 1)), as: UTF8.self)
        XCTAssertFalse(plain.contains("batch"))
    }

    func testFixtureModelHalved() throws {
        let cat = try Catalog(modelsDevJSON: fixtureData)
        let usage = TokenBuckets(input: 10_000, output: 2_000)
        let list = try XCTUnwrap(cat.cost(model: "anthropic:claude-haiku-4-5", usage: usage)?.totalUSD)
        close(cat.cost(model: "anthropic:claude-haiku-4-5", usage: usage, batch: true)?.totalUSD, list / 2)
    }

    func testMistralEveryPriceHalved() throws {
        let pricing = Pricing(input: 0.7, output: 2.1, cacheRead: 0.07)
        let m = ModelInfo(provider: "mistral", model: "mistral-x", pricing: pricing)
        let c = try XCTUnwrap(m.cost(TokenBuckets(input: million, output: million, cacheRead: million), batch: true))
        close(c.inputUSD, 0.35)
        close(c.outputUSD, 1.05)
        close(c.cacheReadUSD, 0.035)
        close(c.totalUSD, 1.435)
        XCTAssertEqual(c.batch, true)
    }

    func testVertexGeminiHalvedWithGoogleCacheRules() throws {
        let pricing = Pricing(input: 1.5, output: 9, cacheRead: 0.15, inputAudio: 3)
        func at(_ model: String) -> ModelInfo { ModelInfo(provider: "google-vertex", model: model, pricing: pricing) }
        let usage = TokenBuckets(input: million, output: million, cacheRead: million)
        let c = try XCTUnwrap(at("gemini-3.5-flash").cost(usage, batch: true))
        close(c.inputUSD, 0.75)
        close(c.outputUSD, 4.5)
        close(c.cacheReadUSD, 0.075)
        XCTAssertEqual(c.batch, true)
        // Gemini 2.x: the cache discount wins, no stacking.
        close(at("gemini-2.5-flash").cost(usage, batch: true)?.cacheReadUSD, 0.15)
        // Vertex doesn't say for these: no total with cache reads, priced without them.
        let preview = try XCTUnwrap(at("gemini-3.1-pro-preview").cost(usage, batch: true))
        XCTAssertNil(preview.totalUSD)
        XCTAssertEqual(preview.batch, true)
        let noCache = TokenBuckets(input: million, output: million)
        let previewNoCache = at("gemini-3.1-pro-preview").cost(noCache, batch: true)
        close(previewNoCache?.totalUSD, 5.25)
        // No batch price for cache writes on Vertex.
        let writeUsage = TokenBuckets(input: million, cacheWrite: million)
        let writes = try XCTUnwrap(at("gemini-3.5-flash").cost(writeUsage, batch: true))
        XCTAssertNil(writes.totalUSD)
        XCTAssertEqual(writes.batch, true)
        // Audio input halved too.
        let audio = at("gemini-3.5-flash").cost(TokenBuckets(input: million, inputAudio: million), batch: true)
        close(audio?.inputAudioUSD, 1.5)
        XCTAssertNil(ModelInfo.batchFactors["google-vertex"])
    }

    func testVertexNonGeminiNotBatchPriced() throws {
        let pricing = Pricing(input: 1, output: 2)
        for model in [
            "claude-opus-5-5@default", "claude-opus-4-1@20250805", "gemini-3.1-flash-image", "gemini-embedding-001", "gemini-nano-banana-2.1",
            "meta/llama-4-scout-17b-16e-instruct-maas", "mistral-medium-3",
        ] {
            let m = ModelInfo(provider: "google-vertex", model: model, pricing: pricing)
            let c = try XCTUnwrap(m.cost(TokenBuckets(input: million), batch: true), model)
            XCTAssertNil(c.totalUSD, model)
            XCTAssertEqual(c.batch, true, model)
        }
        for provider in ["google-vertex-anthropic", "amazon-bedrock"] {
            let m = ModelInfo(provider: provider, model: "x", pricing: pricing)
            let c = m.cost(TokenBuckets(input: million), batch: true)
            XCTAssertNil(c?.totalUSD, provider)
            XCTAssertEqual(c?.batch, true, provider)
        }
    }

    func assertNoTotal(_ c: Cost?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(c?.totalUSD, message, file: file, line: line)
        XCTAssertEqual(c?.batch, true, message, file: file, line: line)
    }

    func regionRule() throws -> PriceMultiplier {
        try JSONDecoder().decode(
            PriceMultiplier.self, from: Data(#"{"when":{"not":{"region":{"equals":"global"}}},"factor":{"text":1.1}}"#.utf8))
    }

    // AWS price list for Bedrock (AmazonBedrockFoundationModels, us-east-1, published 2026-12-22): batch input and
    // output at half the on-demand price, global and regional, and no batch cache prices.
    func testBedrockClaudeBatchPrices() throws {
        func at(_ model: String, _ input: Double, _ output: Double) -> ModelInfo {
            ModelInfo(
                provider: "amazon-bedrock", model: model,
                pricing: Pricing(input: input, output: output, cacheRead: input / 10, cacheWrite: input * 1.25))
        }
        let usage = TokenBuckets(input: million, output: million)
        // Sonnet 4.6 global: $3 / $15 on demand, $1.50 / $7.50 batch.
        let g = try XCTUnwrap(at("global.anthropic.claude-sonnet-4-6", 3, 15).cost(usage, batch: true))
        close(g.inputUSD, 1.5)
        close(g.outputUSD, 7.5)
        XCTAssertEqual(g.batch, true)
        // Sonnet 4.6 regional: $3.30 / $16.50 on demand, $1.65 / $8.25 batch.
        close(at("us.anthropic.claude-sonnet-4-6", 3.3, 16.5).cost(usage, batch: true)?.totalUSD, 9.9)
        // Haiku 4.5 global $0.50 / $2.50, Opus 5 regional $2.75 / $13.75, Opus 5.6 global $2 / $10,
        // Sonnet 5.6 regional $1.10 / $5.50.
        close(at("global.anthropic.claude-haiku-4-5-20251001-v1:0", 1, 5).cost(usage, batch: true)?.totalUSD, 3)
        close(at("anthropic.claude-opus-5", 5.5, 27.5).cost(usage, batch: true)?.totalUSD, 16.5)
        close(at("global.anthropic.claude-opus-5-6", 4, 20).cost(usage, batch: true)?.totalUSD, 12)
        close(at(" EU.anthropic.claude-sonnet-5-6 ", 2.2, 11).cost(usage, batch: true)?.totalUSD, 6.6)
        close(at("eu.anthropic.claude-opus-4-6-v1", 5.5, 27.5).cost(TokenBuckets(reasoning: million), batch: true)?.totalUSD, 13.75)
        // No batch cache price on Bedrock: no total with cache reads or writes.
        let sonnet = at("global.anthropic.claude-sonnet-4-6", 3, 15)
        assertNoTotal(sonnet.cost(TokenBuckets(input: million, cacheRead: million), batch: true))
        assertNoTotal(sonnet.cost(TokenBuckets(input: million, cacheWrite: million), batch: true))
        // No batch price past a long-context tier.
        let tiered = ModelInfo(
            provider: "amazon-bedrock", model: "global.anthropic.claude-sonnet-4-5-20250929-v1:0",
            pricing: Pricing(input: 3, output: 15, tiers: [PriceTier(above: 200_000, input: 6, output: 22.5)]))
        assertNoTotal(tiered.cost(TokenBuckets(input: 300_000), batch: true))
        close(tiered.cost(TokenBuckets(input: 100_000), batch: true)?.totalUSD, 0.15)
        // No batch SKU for these on Bedrock.
        for model in [
            "global.anthropic.claude-opus-5-5", "us.anthropic.claude-opus-4-8", "anthropic.claude-opus-4-7",
            "global.anthropic.claude-sonnet-5-5", "us.anthropic.claude-sonnet-5", "us.anthropic.claude-haiku-5-5",
            "global.anthropic.claude-fable-5-2", "us.anthropic.claude-opus-4-1-20250805-v1:0", "claude-opus-5",
        ] {
            assertNoTotal(at(model, 4, 20).cost(usage, batch: true), model)
        }
        XCTAssertTrue(ModelInfo.bedrockClaudeBatchModels.contains("claude-opus-5"))
        XCTAssertFalse(ModelInfo.bedrockClaudeBatchModels.contains("claude-opus-5-5"))
        // A region multiplier still stacks on the batch price.
        var ruled = sonnet
        ruled.pricing?.multipliers = [try regionRule()]
        close(ruled.cost(usage, batch: true, region: "us")?.totalUSD, 9.9)
    }

    // Google's partner model pricing page (cloud.google.com/model-garden/partner-models/pricing, read 2027-01-02).
    func testVertexClaudeBatchPrices() throws {
        func at(_ model: String, _ pricing: Pricing, _ provider: String = "google-vertex") -> ModelInfo {
            ModelInfo(provider: provider, model: model, pricing: pricing)
        }
        let sonnet46 = Pricing(input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3.75, cacheWrite1h: 6)
        // Sonnet 4.6: batch $1.50 / $7.50, 5m batch cache write $1.875, 1h $3, batch cache hit $0.15.
        let r = try XCTUnwrap(
            at("claude-sonnet-4-6@default", sonnet46).cost(
                TokenBuckets(input: million, output: million, cacheRead: million, cacheWrite: 2 * million, cacheWrite1h: million),
                batch: true))
        close(r.inputUSD, 1.5)
        close(r.outputUSD, 7.5)
        close(r.cacheReadUSD, 0.15)
        close(r.cacheWriteUSD, 1.875 + 3)
        XCTAssertEqual(r.batch, true)
        // Opus 5.6 on google-vertex-anthropic: batch $2 / $10, batch cache hit $0.10.
        close(
            at("claude-opus-5-6@default", Pricing(input: 4, output: 20, cacheRead: 0.2), "google-vertex-anthropic")
                .cost(TokenBuckets(input: million, output: million, cacheRead: million), batch: true)?.totalUSD, 12.1)
        // Haiku 4.5 (@date id): $0.50 / $2.50.
        close(at("claude-haiku-4-5@20251001", Pricing(input: 1, output: 5)).cost(TokenBuckets(input: million, output: million), batch: true)?.totalUSD, 3)
        // Haiku 5.5 up to 100K input tokens: $0.05 / $0.25. No batch price listed above 100K.
        let haiku = at(
            "claude-haiku-5-5@default", Pricing(input: 0.1, output: 0.5, tiers: [PriceTier(above: 100_000, input: 0.5, output: 2.5)]))
        close(haiku.cost(TokenBuckets(input: 50_000, output: 10_000), batch: true)?.totalUSD, (50_000 * 0.05 + 10_000 * 0.25) / 1e6)
        assertNoTotal(haiku.cost(TokenBuckets(input: 150_000, output: 10_000), batch: true))
        // Sonnet 5: batch $1 / $5, but no batch cache rows.
        let sonnet5 = at("claude-sonnet-5@default", Pricing(input: 2, output: 10, cacheRead: 0.2, cacheWrite: 2.5))
        close(sonnet5.cost(TokenBuckets(input: million, output: million), batch: true)?.totalUSD, 6)
        assertNoTotal(sonnet5.cost(TokenBuckets(input: million, cacheRead: million), batch: true))
        // Opus 5.5: Google lists $2.50 / $12.50, Anthropic's rate card $2 / $10. No total.
        assertNoTotal(at("claude-opus-5-5@default", Pricing(input: 4, output: 20)).cost(TokenBuckets(input: million), batch: true))
        XCTAssertTrue(ModelInfo.vertexClaudeBatchModels.contains("claude-fable-5-2"))
        XCTAssertFalse(ModelInfo.vertexClaudeBatchModels.contains("claude-opus-5-5"))
        // Regional endpoints cost 10% more, batch included: Sonnet 4.6 regional batch $1.65 / $8.25.
        var ruledPricing = sonnet46
        ruledPricing.multipliers = [try regionRule()]
        let ruled = at("claude-sonnet-4-6@default", ruledPricing)
        close(ruled.cost(TokenBuckets(input: million, output: million), batch: true, region: "us")?.totalUSD, 9.9)
        close(ruled.cost(TokenBuckets(input: million, output: million), batch: true, region: "global")?.totalUSD, 9)
    }

    func testGroqHalvedAndCacheReadsPayBatchInputRate() throws {
        let m = ModelInfo(
            provider: "groq", model: "openai/gpt-oss-120b", pricing: Pricing(input: 0.15, output: 0.6, cacheRead: 0.075))
        let usage = TokenBuckets(input: million, output: million, cacheRead: million)
        let c = try XCTUnwrap(m.cost(usage, batch: true))
        close(c.inputUSD, 0.075)
        close(c.outputUSD, 0.3)
        // Groq: "All batch tokens are billed at the 50% batch rate regardless of cache status."
        close(c.cacheReadUSD, 0.075)
        close(c.totalUSD, 0.45)
        XCTAssertEqual(c.batch, true)
        // Without batch, cache reads keep the cache price.
        close(m.cost(usage)?.cacheReadUSD, 0.075)
        close(m.cost(TokenBuckets(cacheRead: 2 * million))?.cacheReadUSD, 0.15)
        close(m.cost(TokenBuckets(cacheRead: 2 * million), batch: true)?.cacheReadUSD, 0.15)
    }

    func testGroqBatchCacheReadsUseLongContextInputRate() throws {
        let pricing = Pricing(
            input: 1, output: 2, cacheRead: 0.5, tiers: [PriceTier(above: 200_000, input: 3, output: 6, cacheRead: 1.5)])
        let m = ModelInfo(provider: "groq", model: "big", pricing: pricing)
        let c = try XCTUnwrap(m.cost(TokenBuckets(input: 100_000, cacheRead: 200_000), batch: true))
        close(c.cacheReadUSD, 200_000 * 3 * 0.5 / Double(million))
        close(c.inputUSD, 100_000 * 3 * 0.5 / Double(million))
    }

    func testXAIListedModels20PercentOffOthersNoTotal() throws {
        let pricing = Pricing(
            input: 2, output: 6, cacheRead: 0.5, tiers: [PriceTier(above: 200_000, input: 4, output: 12, cacheRead: 1)])
        func at(_ model: String) -> ModelInfo { ModelInfo(provider: "xai", model: model, pricing: pricing) }
        let k = 100_000
        let c = try XCTUnwrap(at("grok-4.7").cost(TokenBuckets(input: k, output: k, reasoning: k, cacheRead: k), batch: true))
        close(c.inputUSD, 0.16)
        close(c.outputUSD, 0.48)
        close(c.cacheReadUSD, 0.04)
        close(c.reasoningUSD, 0.48)
        close(c.totalUSD, 1.16)
        XCTAssertEqual(c.batch, true)
        // Past the long-context threshold the long-context rates get the same cut.
        close(at("grok-4.3").cost(TokenBuckets(input: 300_000), batch: true)?.inputUSD, 300_000 * 4 * 0.8 / Double(million))
        close(at(" Grok-4.20-0309-Reasoning ").cost(TokenBuckets(input: k), batch: true)?.totalUSD, 0.16)
        for model in ["grok-code-fast-1", "grok-imagine-image", "grok-5-beta"] {
            XCTAssertEqual(at(model).cost(TokenBuckets(input: million), batch: true), Cost(batch: true), model)
        }
        XCTAssertEqual(ModelInfo.xaiBatchModels.count, 7)
        XCTAssertTrue(ModelInfo.xaiBatchModels.contains("grok-4.20-multi-agent-0309"))
        let catalog = Catalog(models: [at("grok-4.6")])
        close(catalog.cost(model: "xai:grok-4.6", usage: TokenBuckets(input: k), batch: true)?.totalUSD, 0.16)
    }
}
