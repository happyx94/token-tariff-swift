import Foundation
import XCTest

@testable import TokenTariff

// DeepSeek Models & Pricing (https://api-docs.deepseek.com/quick_start/pricing), read 2027-01-02: per 1M tokens,
// deepseek-flash off-peak $0.003 cache hit, $0.15 cache miss, $0.60 output; peak $0.006, $0.30, $1.20.
// deepseek-v4-pro off-peak $0.022, $0.66, $1.98; peak $0.044, $1.32, $3.96.
// Peak: 01:00-04:00 and 06:00-10:00 UTC, Monday through Friday, excluding Chinese public holidays.
private func json(_ s: String) -> RawJSON { try! RawJSON(data: Data(s.utf8)) }

final class MultipliersTests: XCTestCase {
    let million = 1_000_000

    func close(_ a: Double?, _ b: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nil, want \(b)", file: file, line: line) }
        XCTAssertEqual(a, b, accuracy: 1e-12, file: file, line: line)
    }

    func date(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)!
    }


    // models.dev v1 prices (off-peak), no multipliers: DeepSeek gets the built-in peak rule.
    var v1: Catalog { Catalog(models: [
        ModelInfo(provider: "deepseek", model: "deepseek-flash", pricing: Pricing(input: 0.15, output: 0.6, cacheRead: 0.003)),
        ModelInfo(provider: "deepseek", model: "deepseek-v4-pro", pricing: Pricing(input: 0.66, output: 1.98, cacheRead: 0.022)),
        ModelInfo(provider: "acme", model: "x", pricing: Pricing(input: 1, output: 1)),
    ]) }

    var usage: TokenBuckets { TokenBuckets(input: million, output: million, cacheRead: million) }

    func flash(_ at: Date?, isHoliday: (@Sendable (String, Date) -> Bool)? = nil, region: String? = nil) -> Cost {
        v1.cost(model: "deepseek:deepseek-flash", usage: usage, at: at, region: region, isHoliday: isHoliday)!
    }

    func testPeakHoursCostTwiceTheOffPeakPrice() {
        // Monday 2027-01-04, 02:30 UTC.
        let c = flash(date("2027-01-04T02:30:00Z"))
        close(c.inputUSD, 0.3)
        close(c.cacheReadUSD, 0.006)
        close(c.outputUSD, 1.2)
        close(c.totalUSD, 1.506)
        XCTAssertEqual(c.multiplier, 2)

        let pro = v1.cost(model: "deepseek:deepseek-v4-pro", usage: usage, at: date("2027-01-04T07:00:00Z"))!
        close(pro.inputUSD, 1.32)
        close(pro.cacheReadUSD, 0.044)
        close(pro.outputUSD, 3.96)
        XCTAssertEqual(pro.multiplier, 2)
    }

    func testWindowEdgesAndWeekends() {
        func off(_ s: String, line: UInt = #line) {
            let c = flash(date(s))
            close(c.totalUSD, 0.753, line: line)
            XCTAssertNil(c.multiplier, line: line)
        }
        func peak(_ s: String, line: UInt = #line) { close(flash(date(s)).totalUSD, 1.506, line: line) }
        off("2027-01-04T00:59:59Z")
        peak("2027-01-04T01:00:00Z")
        peak("2027-01-04T03:59:00Z")
        off("2027-01-04T04:00:00Z")
        off("2027-01-04T05:59:00Z")
        peak("2027-01-04T06:00:00Z")
        peak("2027-01-04T09:59:00Z")
        off("2027-01-04T10:00:00Z")
        off("2027-01-09T02:00:00Z")  // Saturday
        off("2027-01-10T07:00:00Z")  // Sunday
    }

    func testWithoutATheListPriceStays() {
        let c = flash(nil)
        close(c.totalUSD, 0.753)
        XCTAssertNil(c.multiplier)
        XCTAssertEqual(v1.cost(model: "deepseek:deepseek-flash", usage: usage), c)
        // A region alone doesn't touch the time rule.
        XCTAssertNil(flash(nil, region: "us").multiplier)
        // Other providers get no built-in rule.
        XCTAssertNil(v1.cost(model: "acme:x", usage: usage, at: date("2027-01-04T02:00:00Z"))!.multiplier)
        XCTAssertEqual(v1.model("deepseek:deepseek-flash")!.multipliers, [.deepseekPeak])
    }

    func testIsHolidayTurnsAChineseHolidayOffPeak() {
        // Friday 2027-01-01 is New Year's Day, a Chinese public holiday.
        let newYear = date("2027-01-01T02:00:00Z")
        close(flash(newYear, isHoliday: { country, at in country == "CN" && at == newYear }).totalUSD, 0.753)
        // Without the hook a holiday counts as a normal weekday.
        close(flash(newYear).totalUSD, 1.506)
        close(flash(date("2027-01-04T02:00:00Z"), isHoliday: { _, _ in false }).totalUSD, 1.506)
    }

    // A models.dev-shaped catalog with v2 multipliers in `cost.multipliers`.
    var md: Catalog { try! Catalog(modelsDev: json(#"""
        {"acme": {"id": "acme", "models": {
          "regional": {"cost": {"input": 2, "output": 10, "cache_read": 0.2, "cache_write": 2.5, "input_audio": 4,
            "multipliers": [
              {"when": {"not": {"region": {"equals": "global"}}}, "factor": {"text": 1.1}},
              {"when": {"batch": {"equals": true}}, "factor": {"text": 0.5}},
              {"when": {"service_tier": {"equals": "priority"}}, "factor": 2},
              {"when": {"megapixels": {"gte": 16}}, "factor": 0.5}
            ]}},
          "promo": {"cost": {"input": 1, "output": 4, "multipliers": [{"when": {"date": {"lt": "2027-01-15"}}, "factor": 0.8}]}},
          "split": {"cost": {"input": 1, "output": 2, "cache_read": 0.1, "cache_write": 1.25,
            "multipliers": [{"when": {"region": {"in": ["us", "eu"]}},
              "factor": {"text": {"input": {"price": 2, "cache": {"read": 2.5}}, "output": 3}}}]}},
          "audio": {"cost": {"input": 1, "output": 2, "input_audio": 4,
            "multipliers": [{"when": {"region": {"equals": "eu"}}, "factor": {"audio": 1.5}}]}}
        }}}
        """#)) }

    func testDecodingKeepsTimeAndRegionRulesOnly() {
        let m = md.model("acme:regional")!
        XCTAssertEqual(m.pricing?.multipliers.count, 1)
        XCTAssertEqual(m.pricing?.multipliers.first?.when, json(#"{"not": {"region": {"equals": "global"}}}"#))
        // Bad rules are dropped.
        let bad = PriceMultiplier.parse(json(#"""
            [{"when": {"utc_hours": {"gte": "25:00"}}, "factor": 2},
             {"when": {"region": {"equals": "us"}}, "factor": {"video": 0.8}},
             {"when": {"region": {"equals": "us"}}, "factor": 100},
             {"when": {}, "factor": 2}]
            """#))
        XCTAssertEqual(bad, [])
    }

    func testRegionOnlyWhenGiven() {
        let u = TokenBuckets(input: million, output: million, cacheRead: million, cacheWrite: million)
        close(md.cost(model: "acme:regional", usage: u)?.totalUSD, 2 + 10 + 0.2 + 2.5)
        XCTAssertNil(md.cost(model: "acme:regional", usage: u, region: "global")?.multiplier)
        let us = md.cost(model: "acme:regional", usage: u, region: "US")!
        close(us.inputUSD, 2.2)
        close(us.outputUSD, 11)
        close(us.cacheReadUSD, 0.22)
        close(us.cacheWriteUSD, 2.75)
        close(us.multiplier, 1.1)
        // A text factor leaves audio input at the list price.
        let a = md.cost(model: "acme:regional", usage: TokenBuckets(input: million, inputAudio: million / 2), region: "eu")!
        close(a.inputAudioUSD, 2)
        close(a.inputUSD, 2 + 1.1)
    }

    func testDateRule() {
        let u = TokenBuckets(input: million, output: million)
        close(md.cost(model: "acme:promo", usage: u)?.totalUSD, 5)
        close(md.cost(model: "acme:promo", usage: u, at: date("2027-01-14T23:59:00Z"))?.totalUSD, 4)
        close(md.cost(model: "acme:promo", usage: u, at: date("2027-01-15T00:00:00Z"))?.totalUSD, 5)
    }

    func testPerPriceAndAudioFactors() {
        let c = md.cost(
            model: "acme:split",
            usage: TokenBuckets(input: million, output: million, reasoning: million, cacheRead: million, cacheWrite: million),
            region: "us")!
        close(c.inputUSD, 2)
        close(c.cacheReadUSD, 0.25)
        close(c.cacheWriteUSD, 1.25)
        close(c.outputUSD, 6)
        close(c.reasoningUSD, 6)
        let a = md.cost(model: "acme:audio", usage: TokenBuckets(input: million, output: million, inputAudio: million / 2), region: "eu")!
        close(a.inputAudioUSD, 3)
        close(a.inputUSD, 3 + 0.5)
        close(a.outputUSD, 2)
    }

    func testStacksOnBatchAndModes() {
        let us = [PriceMultiplier(when: json(#"{"region": {"equals": "us"}}"#), factor: json(#"{"text": 1.1}"#))]
        let c = Catalog(models: [
            ModelInfo(
                provider: "anthropic", model: "claude-x", pricing: Pricing(input: 4, output: 20, multipliers: us),
                modes: ["fast": ModelMode(pricing: Pricing(input: 8, output: 40))]),
            ModelInfo(
                provider: "openai", model: "gpt-x", pricing: Pricing(input: 2, output: 8, multipliers: us),
                modes: ["flex": ModelMode(serviceTier: "flex", pricing: Pricing(input: 1, output: 4))]),
        ])
        let u = TokenBuckets(input: million, output: million)
        close(c.cost(model: "anthropic:claude-x", usage: u, batch: true, region: "us")?.totalUSD, 12 * 1.1)
        close(c.cost(model: "anthropic:claude-x", usage: u, mode: "fast", region: "us")?.totalUSD, 48 * 1.1)
        let flex = c.cost(model: "openai:gpt-x", usage: u, serviceTier: "flex", region: "us")!
        XCTAssertEqual(flex.mode, "flex")
        close(flex.totalUSD, 5 * 1.1)
    }

    func testMatchingRulesMultiply() {
        let m = ModelInfo(
            provider: "acme", model: "x",
            pricing: Pricing(
                input: 1, output: 1,
                multipliers: [
                    PriceMultiplier(when: json(#"{"region": {"equals": "us"}}"#), factor: .number(1.1)),
                    PriceMultiplier(when: json(#"{"utc_days": {"in": ["mon"]}}"#), factor: .number(2)),
                ]))
        let u = TokenBuckets(input: million)
        close(m.cost(u, at: date("2027-01-04T12:00:00Z"), region: "us")?.totalUSD, 2.2)
        close(m.cost(u, at: date("2027-01-04T12:00:00Z"))?.totalUSD, 2)
        close(m.cost(u, region: "us")?.totalUSD, 1.1)
    }

    func testPricingRoundTripsThroughCodable() throws {
        let p = md.model("acme:split")!.pricing!
        let back = try JSONDecoder().decode(Pricing.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back, p)
    }
}
