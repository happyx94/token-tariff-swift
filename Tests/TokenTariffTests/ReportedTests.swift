import Foundation
import XCTest

import TokenTariff

final class ReportedTests: XCTestCase {
    func testOpenRouterUsageAlsoWorksForBuckets() throws {
        let data = Data(#"{"prompt_tokens":10,"completion_tokens":4,"cost":0.000087}"#.utf8)
        let report = try XCTUnwrap(ReportedCost(usageJSON: data))
        XCTAssertEqual(report.totalUSD, 0.000087)
        XCTAssertNil(report.byok)
        XCTAssertNil(report.marketUSD)
        XCTAssertNil(report.upstreamUSD)
        XCTAssertEqual(try TokenBuckets(usageJSON: data), TokenBuckets(input: 10, output: 4))
    }

    func testZeroGatewayCostWithAnUpstreamCharge() throws {
        let data = Data(#"{"cost":0,"is_byok":true,"cost_details":{"upstream_inference_cost":0.0012}}"#.utf8)
        let report = try XCTUnwrap(ReportedCost(usageJSON: data))
        XCTAssertEqual(report.totalUSD, 0)
        XCTAssertEqual(report.byok, true)
        XCTAssertEqual(report.upstreamUSD, 0.0012)
        XCTAssertNil(report.marketUSD)
    }

    func testMarketCostAlone() throws {
        let report = try XCTUnwrap(ReportedCost(usageJSON: Data(#"{"market_cost":0.0004}"#.utf8)))
        XCTAssertEqual(report.marketUSD, 0.0004)
        XCTAssertNil(report.totalUSD)
        XCTAssertNil(report.byok)
        XCTAssertNil(report.upstreamUSD)
    }

    func testCamelCaseAndDecimalStrings() throws {
        let usage = try RawJSON(data: Data(#"""
            {"isByok":false,"costDetails":{"upstreamInferenceCost":" 1.2e-3 "},"marketCost":"0.003"}
            """#.utf8))
        let report = try XCTUnwrap(ReportedCost(usage: usage))
        XCTAssertEqual(report.byok, false)
        XCTAssertEqual(report.upstreamUSD, 0.0012)
        XCTAssertEqual(report.marketUSD, 0.003)
        XCTAssertNil(report.totalUSD)
    }

    func testMissingAndInvalidCosts() throws {
        for json in [#"{"total_tokens":123}"#, #"{"is_byok":true}"#, #"{"cost":false}"#,
                     #"{"cost":"-1"}"#, #"{"cost":"1e309"}"#, #"{"cost":"$1"}"#, "null", "[]"] {
            XCTAssertNil(try ReportedCost(usageJSON: Data(json.utf8)), json)
        }
        for amount in [Double.nan, .infinity, -1] {
            XCTAssertNil(ReportedCost(usage: .object(["cost": .number(amount)])))
        }
        XCTAssertThrowsError(try ReportedCost(usageJSON: Data("{".utf8)))
    }

    func testRawUsageUnwrapsOnlyOnceAndDefersToExplicitCost() throws {
        let nested: RawJSON = .object(["raw": .object(["cost": .number(1)])])
        XCTAssertEqual(ReportedCost(usage: nested)?.totalUSD, 1)
        XCTAssertNil(ReportedCost(usage: .object(["raw": nested])))
        let both: RawJSON = .object(["cost": .number(0), "raw": .object(["cost": .number(1)])])
        XCTAssertEqual(ReportedCost(usage: both)?.totalUSD, 0)
        // A null cost is present, as in the npm version, so raw is not read.
        XCTAssertNil(try ReportedCost(usageJSON: Data(#"{"cost":null,"raw":{"cost":1}}"#.utf8)))
    }
}
