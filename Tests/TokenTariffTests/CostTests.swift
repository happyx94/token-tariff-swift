import Foundation
import XCTest

@testable import TokenTariff

final class CostTests: XCTestCase {
    func catalog() throws -> Catalog { try Catalog(modelsDevJSON: fixtureData) }

    func close(_ a: Double?, _ b: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nil, want \(b)", file: file, line: line) }
        XCTAssertEqual(a, b, accuracy: 1e-12, file: file, line: line)
    }

    func testChatCost() throws {
        let usage = TokenBuckets(input: 800, output: 200, reasoning: 100, cacheRead: 200)
        let c = try XCTUnwrap(catalog().cost(model: "openai:gpt-4o", usage: usage))
        close(c.inputUSD, 0.002)
        close(c.outputUSD, 0.002)
        close(c.reasoningUSD, 0.001)
        close(c.cacheReadUSD, 0.00025)
        close(c.cacheWriteUSD, 0)
        close(c.totalUSD, 0.00525)
        XCTAssertNil(c.inputAudioUSD)
    }

    func testLongContextTier() throws {
        let m = try XCTUnwrap(catalog().model("openai:gpt-5.6"))
        let over = try XCTUnwrap(m.cost(TokenBuckets(input: 300_000, output: 1000)))
        close(over.inputUSD, 3.0)
        close(over.outputUSD, 0.045)
        close(over.totalUSD, 3.045)
        // The threshold counts cache reads too, and the tier prices them.
        let cached = try XCTUnwrap(m.cost(TokenBuckets(input: 100_000, cacheRead: 200_000)))
        close(cached.inputUSD, 1.0)
        close(cached.cacheReadUSD, 0.2)
        let under = try XCTUnwrap(m.cost(TokenBuckets(input: 272_000)))
        close(under.inputUSD, 1.36)
    }

    func testCacheWriteLifetimes() throws {
        let haiku = try XCTUnwrap(catalog().model("claude-haiku-4-5"))
        let c = try XCTUnwrap(haiku.cost(TokenBuckets(cacheWrite: 1000, cacheWrite1h: 600)))
        let haikuWant: Double = 1700 / 1e6  // 400 at 1.25, 600 at 2
        close(c.cacheWriteUSD, haikuWant)

        let gpt56 = try XCTUnwrap(catalog().model("openai:gpt-5.6"))
        close(gpt56.cost(TokenBuckets(cacheWrite: 100, cacheWrite12h: 100))?.cacheWriteUSD, 100 * 12.5 / 1e6)
        // No write price listed: 12h writes cost the input price.
        let gpt4o = try XCTUnwrap(catalog().model("openai:gpt-4o"))
        close(gpt4o.cost(TokenBuckets(cacheWrite: 100, cacheWrite12h: 100))?.cacheWriteUSD, 100 * 2.5 / 1e6)

        let custom = Pricing(input: 1, cacheWrite1h: 7, cacheWrite12h: 9)
        let want: Double = 170 / 1e6  // 10 at 1, 10 at 7, 10 at 9
        close(custom.cost(TokenBuckets(cacheWrite: 30, cacheWrite1h: 10, cacheWrite12h: 10)).cacheWriteUSD, want)
    }

    func testAudio() throws {
        let rt = try XCTUnwrap(catalog().model("openai/gpt-realtime-2"))
        let c = try XCTUnwrap(rt.cost(TokenBuckets(input: 700, output: 500, cacheRead: 300, inputAudio: 600, outputAudio: 400)))
        close(c.inputAudioUSD, 0.0192)
        close(c.inputUSD, 0.0196)
        close(c.outputAudioUSD, 0.0256)
        close(c.outputUSD, 0.028)
        close(c.cacheReadUSD, 0.00012)
        close(c.totalUSD, 0.04772)

        // No audio output price: audio output uses the text price.
        let lite = try XCTUnwrap(catalog().model("gemini-2.5-flash-lite"))
        let l = try XCTUnwrap(lite.cost(TokenBuckets(input: 1000, output: 100, inputAudio: 1000, outputAudio: 100)))
        close(l.inputUSD, 1000 * 0.3 / 1e6)
        close(l.outputUSD, 100 * 0.4 / 1e6)
    }

    func testTierNeverPricesAudioBelowText() {
        let p = Pricing(input: 1, output: 1, inputAudio: 0.5, tiers: [PriceTier(above: 10, input: 3)])
        close(p.cost(TokenBuckets(input: 20, inputAudio: 20)).inputUSD, 20 * 3 / 1e6)
        close(p.cost(TokenBuckets(input: 5, inputAudio: 5)).inputUSD, 5 * 0.5 / 1e6)
    }

    func testMissingPrices() throws {
        let p = Pricing(output: 1)
        let c = p.cost(TokenBuckets(input: 10, output: 10))
        XCTAssertNil(c.inputUSD)
        XCTAssertNil(c.cacheReadUSD)
        close(c.totalUSD, 10 / 1e6)
        XCTAssertNil(Pricing().cost(TokenBuckets(input: 1)).totalUSD)
        XCTAssertNil(Pricing(inputAudio: 2).cost(TokenBuckets(input: 10, inputAudio: 5)).inputUSD)
        close(Pricing(inputAudio: 2).cost(TokenBuckets(input: 10, inputAudio: 10)).inputUSD, 20 / 1e6)
        XCTAssertNil(try catalog().cost(model: "nope:nope", usage: TokenBuckets(input: 1)))
        XCTAssertNil(try catalog().cost(model: "openai:free-thing", usage: TokenBuckets(input: 1)))
    }

    func testFromRawUsage() throws {
        let raw = #"{"input_tokens": 50, "output_tokens": 200, "cache_read_input_tokens": 5000}"#
        let usage = try TokenBuckets(usageJSON: Data(raw.utf8))
        let want: Double = 1550 / 1e6  // 50 at 1, 200 at 5, 5000 at 0.1
        close(try catalog().cost(model: "anthropic:claude-haiku-4-5-20251001", usage: usage)?.totalUSD, want)
    }

    func testCostIsCodable() throws {
        let c = Cost(inputUSD: 1, totalUSD: 1)
        XCTAssertEqual(try JSONDecoder().decode(Cost.self, from: JSONEncoder().encode(c)), c)
    }
}

final class ContextTests: XCTestCase {
    func testRemainingAndCompact() throws {
        let c = try Catalog(modelsDevJSON: fixtureData)
        let gpt4o = try XCTUnwrap(c.model("openai:gpt-4o"))
        let usage = TokenBuckets(input: 100_000, output: 5000, cacheRead: 2400)
        XCTAssertEqual(gpt4o.remainingContext(usage), 25_600)
        XCTAssertEqual(gpt4o.remainingContext(usage, reserveOutput: 16_384), 9_216)
        XCTAssertEqual(gpt4o.remainingContext(TokenBuckets(input: 500_000)), 0)
        XCTAssertTrue(gpt4o.shouldCompact(usage))
        XCTAssertFalse(gpt4o.shouldCompact(usage, threshold: 0.9))
        XCTAssertEqual(try XCTUnwrap(gpt4o.contextUsed(usage)), 102_400.0 / 128_000.0, accuracy: 1e-12)

        // A separate input limit wins when it is smaller.
        let gpt56 = try XCTUnwrap(c.model("openai:gpt-5.6"))
        XCTAssertEqual(gpt56.remainingContext(TokenBuckets()), 922_000)
        XCTAssertEqual(gpt56.remainingContext(TokenBuckets(), reserveOutput: 200_000), 850_000)

        let none = ModelInfo(provider: "p", model: "m")
        XCTAssertNil(none.remainingContext(usage))
        XCTAssertFalse(none.shouldCompact(usage))
        let tiny = ModelInfo(provider: "p", model: "m", limits: ModelLimits(context: 10))
        XCTAssertEqual(tiny.remainingContext(TokenBuckets(), reserveOutput: 50), 0)
        XCTAssertEqual(tiny.contextUsed(TokenBuckets(input: 1), reserveOutput: 50), .infinity)
        XCTAssertEqual(tiny.contextUsed(TokenBuckets(), reserveOutput: 50), 0)
    }
}
