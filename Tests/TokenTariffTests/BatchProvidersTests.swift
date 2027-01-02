import Foundation
import XCTest

@testable import TokenTariff

/// Azure, Alibaba, Moonshot and Scaleway batch prices, at their real list prices so the doc numbers can be checked.
final class BatchProvidersTests: XCTestCase {
    let million = 1_000_000

    let catalog: Catalog = {
        let us = [
            PriceMultiplier(
                when: try! RawJSON(data: Data(#"{"region": {"in": ["us", "eu"]}}"#.utf8)),
                factor: try! RawJSON(data: Data(#"{"text": 1.1}"#.utf8))),
            PriceMultiplier(
                when: try! RawJSON(data: Data(#"{"region": {"equals": "apac"}}"#.utf8)),
                factor: try! RawJSON(data: Data(#"{"text": 1.2}"#.utf8))),
        ]
        return Catalog(models: [
            ModelInfo(provider: "azure", model: "gpt-5", pricing: Pricing(input: 1.25, output: 10, cacheRead: 0.125)),
            ModelInfo(
                provider: "azure", model: "gpt-5.1",
                pricing: Pricing(input: 1.25, output: 10, cacheRead: 0.125, multipliers: us)),
            ModelInfo(
                provider: "azure", model: "gpt-5.5",
                pricing: Pricing(
                    input: 5, output: 30, cacheRead: 0.5,
                    tiers: [PriceTier(above: 272_000, input: 10, output: 45, cacheRead: 1)], multipliers: us)),
            ModelInfo(
                provider: "azure", model: "gpt-5.4",
                pricing: Pricing(
                    input: 2.5, output: 15, cacheRead: 0.25,
                    tiers: [PriceTier(above: 272_000, input: 5, output: 22.5, cacheRead: 0.5)])),
            ModelInfo(provider: "azure", model: "gpt-4.1", pricing: Pricing(input: 2, output: 8, cacheRead: 0.5)),
            ModelInfo(
                provider: "azure", model: "gpt-5.6-sol",
                pricing: Pricing(input: 4, output: 20, cacheRead: 0.4, cacheWrite: 5)),
            ModelInfo(
                provider: "alibaba", model: "qwen3.8-max",
                pricing: Pricing(input: 2, output: 6, cacheRead: 0.25, cacheWrite: 2.5)),
            ModelInfo(provider: "alibaba", model: "qwen4-max", pricing: Pricing(input: 1.413, output: 4.24)),
            ModelInfo(provider: "alibaba-cn", model: "qwen4-max", pricing: Pricing(input: 1.413, output: 4.24)),
            ModelInfo(
                provider: "moonshotai", model: "kimi-k3",
                pricing: Pricing(input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3)),
            ModelInfo(
                provider: "moonshotai", model: "kimi-k3.2-flash",
                pricing: Pricing(input: 0.3, output: 1.2, cacheRead: 0.006)),
            ModelInfo(
                provider: "moonshotai-cn", model: "kimi-k3.1-pro",
                pricing: Pricing(input: 2, output: 10, cacheRead: 0.2)),
            ModelInfo(
                provider: "moonshotai", model: "kimi-k2.7-code",
                pricing: Pricing(input: 0.95, output: 4, cacheRead: 0.19)),
            ModelInfo(
                provider: "moonshotai", model: "kimi-k2.6",
                pricing: Pricing(input: 0.95, output: 4, cacheRead: 0.16)),
            ModelInfo(
                provider: "moonshotai-cn", model: "kimi-k2.6",
                pricing: Pricing(input: 0.95, output: 4, cacheRead: 0.16)),
            ModelInfo(
                provider: "alibaba-cn", model: "qwen3.7-max",
                pricing: Pricing(input: 2.5, output: 7.5, cacheRead: 0.5, cacheWrite: 3.125)),
            ModelInfo(provider: "scaleway", model: "some-model", pricing: Pricing(input: 0.9, output: 0.9)),
        ])
    }()

    func close(_ a: Double?, _ b: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nil, want \(b)", file: file, line: line) }
        XCTAssertEqual(a, b, accuracy: 1e-9, file: file, line: line)
    }

    func noTotal(_ c: Cost?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(c?.batch, true, file: file, line: line)
        XCTAssertNil(c?.totalUSD, file: file, line: line)
    }

    // Azure retail price list, GPT 5 global batch: $0.625 input, $0.0625 cached, $5 output.
    func testAzureHalfOfGlobalStandard() throws {
        let c = try XCTUnwrap(
            catalog.cost(
                model: "azure:gpt-5", usage: TokenBuckets(input: million, output: million, cacheRead: million),
                batch: true))
        close(c.inputUSD, 0.625)
        close(c.cacheReadUSD, 0.0625)
        close(c.outputUSD, 5)
        XCTAssertEqual(c.batch, true)
    }

    // GPT-5.5 long context global batch: $5 input, $0.50 cached, $22.50 output. Data Zone: $5.50 input.
    func testAzureLongContextAndDataZone() throws {
        let usage = TokenBuckets(input: 300_000, output: million, cacheRead: 100_000)
        // 400K prompt tokens, past the 272K threshold.
        let want: Double = (300_000.0 * 5 + 100_000.0 * 0.5) / 1e6 + 22.5
        close(catalog.cost(model: "azure:gpt-5.5", usage: usage, batch: true)?.totalUSD, want)
        let dz = try XCTUnwrap(
            catalog.cost(model: "azure:gpt-5.5", usage: TokenBuckets(input: 300_000), batch: true, region: "us"))
        close(dz.totalUSD, 1.65)
        XCTAssertEqual(dz.multiplier, 1.1)
        // GPT-5.5 has an APAC Data Zone standard meter but no APAC batch meter, so an APAC batch call gives no total.
        noTotal(catalog.cost(model: "azure:gpt-5.5", usage: TokenBuckets(input: 1000), batch: true, region: "apac"))
        close(catalog.cost(model: "azure:gpt-5.5", usage: TokenBuckets(input: 100_000), region: "apac")?.totalUSD, 0.6)
    }

    // GPT-5.1 APAC Data Zone batch meters: $0.75 input, $0.075 cached, $6 output (1.2x global batch). US Data Zone
    // batch: $0.6875 / $0.06875 / $5.50. APAC Data Zone standard: $1.50 / $0.15 / $12.
    func testAzureAPACDataZoneGPT51() throws {
        let usage = TokenBuckets(input: million, output: million, cacheRead: million)
        let c = try XCTUnwrap(catalog.cost(model: "azure:gpt-5.1", usage: usage, batch: true, region: "apac"))
        close(c.inputUSD, 0.75)
        close(c.cacheReadUSD, 0.075)
        close(c.outputUSD, 6)
        XCTAssertEqual(c.multiplier, 1.2)
        close(catalog.cost(model: "azure:gpt-5.1", usage: usage, batch: true, region: "us")?.totalUSD, 0.6875 + 0.06875 + 5.5)
        close(catalog.cost(model: "azure:gpt-5.1", usage: usage, batch: true)?.totalUSD, 0.625 + 0.0625 + 5)
        close(catalog.cost(model: "azure:gpt-5.1", usage: usage, region: "apac")?.totalUSD, 1.5 + 0.15 + 12)
    }

    // GPT-4.1 batch: $1 / $4, no cached meter. GPT-5.4 cached batch is $0.13, not half of $0.25.
    func testAzureNoBatchCacheMeter() {
        close(catalog.cost(model: "azure:gpt-4.1", usage: TokenBuckets(input: million, output: million), batch: true)?.totalUSD, 5)
        noTotal(catalog.cost(model: "azure:gpt-4.1", usage: TokenBuckets(input: million, cacheRead: 1), batch: true))
        close(
            catalog.cost(model: "azure:gpt-5.4", usage: TokenBuckets(input: 100_000, output: million), batch: true)?
                .totalUSD, 0.125 + 7.5)
        noTotal(catalog.cost(model: "azure:gpt-5.4", usage: TokenBuckets(input: 100_000, cacheRead: 1), batch: true))
    }

    func testAzureGapsAndUnlistedModels() {
        noTotal(catalog.cost(model: "azure:gpt-5.4", usage: TokenBuckets(input: 300_000), batch: true))
        noTotal(catalog.cost(model: "azure:gpt-5.6-sol", usage: TokenBuckets(input: million), batch: true))
    }

    // Alibaba: batch input and output at 50% of real time; batch doesn't support context cache.
    func testAlibabaHalfAndNoCache() throws {
        let c = try XCTUnwrap(
            catalog.cost(model: "alibaba:qwen3.8-max", usage: TokenBuckets(input: million, output: million), batch: true))
        close(c.inputUSD, 1)
        close(c.outputUSD, 3)
        noTotal(catalog.cost(model: "alibaba:qwen3.8-max", usage: TokenBuckets(input: million, cacheRead: 1), batch: true))
        noTotal(catalog.cost(model: "alibaba:qwen3.8-max", usage: TokenBuckets(input: million, cacheWrite: 1), batch: true))
    }

    func testAlibabaListDependsOnRegion() {
        noTotal(catalog.cost(model: "alibaba:qwen4-max", usage: TokenBuckets(input: million), batch: true))
        close(catalog.cost(model: "alibaba-cn:qwen4-max", usage: TokenBuckets(input: million), batch: true)?.totalUSD, 1.413 / 2)
        noTotal(catalog.cost(model: "alibaba-cn:qwen3.7-max", usage: TokenBuckets(input: million, cacheWrite: 1), batch: true))
    }

    // Moonshot: batch inference costs 60% of the standard price.
    func testMoonshotSixtyPercent() throws {
        let usage = TokenBuckets(input: million, output: million, cacheRead: million, cacheWrite: million)
        let c = try XCTUnwrap(catalog.cost(model: "moonshotai:kimi-k3", usage: usage, batch: true))
        close(c.inputUSD, 1.8)
        close(c.outputUSD, 9)
        close(c.cacheReadUSD, 0.18)
        close(c.cacheWriteUSD, 1.8)
        noTotal(catalog.cost(model: "moonshotai:kimi-k3.2-flash", usage: TokenBuckets(input: million), batch: true))
        // Kimi K3.1 Pro on the China platform: $2 / $10 list, $1.20 / $6 in a batch.
        close(
            catalog.cost(model: "moonshotai-cn:kimi-k3.1-pro", usage: TokenBuckets(input: million, output: million), batch: true)?
                .totalUSD, 7.2)
    }

    // platform.kimi.ai/docs/pricing/batch, read 2027-01-02: K2.7 Code and K2.6 at $0.57 in, $2.40 out, cache hits
    // $0.114 and $0.10, no cache write price.
    func testMoonshotKimiK2() throws {
        let usage = TokenBuckets(input: million, output: million, cacheRead: million)
        let code = try XCTUnwrap(catalog.cost(model: "moonshotai:kimi-k2.7-code", usage: usage, batch: true))
        close(code.inputUSD, 0.57)
        close(code.outputUSD, 2.4)
        close(code.cacheReadUSD, 0.114)
        let k26 = try XCTUnwrap(catalog.cost(model: "moonshotai:kimi-k2.6", usage: usage, batch: true))
        close(k26.inputUSD, 0.57)
        close(k26.outputUSD, 2.4)
        // Listed as $0.10, not 60% of $0.16.
        close(k26.cacheReadUSD, 0.1)
        noTotal(catalog.cost(model: "moonshotai:kimi-k2.6", usage: TokenBuckets(input: million, cacheWrite: 1), batch: true))
        noTotal(
            catalog.cost(model: "moonshotai:kimi-k2.7-code", usage: TokenBuckets(input: million, cacheWrite: 1), batch: true))
        close(
            catalog.cost(model: "moonshotai-cn:kimi-k2.6", usage: TokenBuckets(input: million, cacheRead: million), batch: true)?
                .totalUSD, 0.57 + 0.096)
        close(
            catalog.cost(model: "moonshotai:kimi-k2.6", usage: TokenBuckets(input: million, cacheRead: million, cacheWrite: million))?
                .totalUSD, 0.95 + 0.16 + 0.95)
    }

    func testScalewayHalf() {
        close(
            catalog.cost(model: "scaleway:some-model", usage: TokenBuckets(input: million, output: million), batch: true)?
                .totalUSD, 0.9)
    }

    func testListsMatchTypeScript() {
        XCTAssertEqual(ModelInfo.azureOpenAIBatchModels.count, 17)
        XCTAssertEqual(ModelInfo.alibabaBatchModels["alibaba"]?.count, 5)
        XCTAssertEqual(ModelInfo.alibabaBatchModels["alibaba-cn"]?.count, 24)
        XCTAssertEqual(ModelInfo.moonshotBatchModels, ["kimi-k3", "kimi-k3.1-pro", "kimi-k2.7-code", "kimi-k2.6"])
    }
}
