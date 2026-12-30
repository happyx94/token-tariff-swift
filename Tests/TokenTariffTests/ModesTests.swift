import Foundation
import XCTest

@testable import TokenTariff

final class ModesTests: XCTestCase {
    func catalog() throws -> Catalog { try Catalog(modelsDevJSON: fixtureData) }

    func close(_ a: Double?, _ b: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nil, want \(b)", file: file, line: line) }
        XCTAssertEqual(a, b, accuracy: 1e-9, file: file, line: line)
    }

    let million = 1_000_000

    func testReadsModes() throws {
        let m = try XCTUnwrap(catalog().model("openai:gpt-5.6"))
        XCTAssertEqual(m.modes.keys.sorted(), ["fast", "flex", "pro", "ultrafast"])
        XCTAssertEqual(m.modes["fast"]?.serviceTier, "priority")
        XCTAssertEqual(m.modes["fast"]?.pricing, Pricing(input: 10, output: 60, cacheRead: 1, cacheWrite: 12.5))
        XCTAssertEqual(m.modes["pro"], ModelMode())
        XCTAssertEqual(m.modes["ultrafast"], ModelMode(serviceTier: "ultrafast"))
        XCTAssertNil(m.modes["broken"])
        XCTAssertNil(m.modes["bad name"])
        XCTAssertEqual(try catalog().model("openai:gpt-4o")?.modes, [:])
    }

    func testNoModeIsListPrice() throws {
        let c = try XCTUnwrap(catalog().cost(model: "openai:gpt-5.6", usage: TokenBuckets(input: 100_000)))
        close(c.totalUSD, 0.5)
        XCTAssertNil(c.mode)
    }

    // Under gpt-5.6's 272K long-context threshold.
    let short = TokenBuckets(input: 100_000, output: 100_000)

    func testModeByNameAndTier() throws {
        let cat = try catalog()
        let usage = short
        let fast = try XCTUnwrap(cat.cost(model: "openai:gpt-5.6", usage: usage, mode: "FAST"))
        close(fast.totalUSD, 7)
        XCTAssertEqual(fast.mode, "fast")
        let priority = try XCTUnwrap(cat.cost(model: "openai:gpt-5.6", usage: usage, serviceTier: "priority"))
        XCTAssertEqual(priority.mode, "fast")
        let flex = try XCTUnwrap(cat.cost(model: "openai:gpt-5.6", usage: usage, serviceTier: " Flex "))
        close(flex.totalUSD, 1.75)
        // A tier that names a mode works too.
        XCTAssertEqual(cat.cost(model: "openai:gpt-5.6", usage: usage, serviceTier: "fast")?.mode, "fast")
        // mode wins over serviceTier.
        XCTAssertEqual(cat.cost(model: "openai:gpt-5.6", usage: usage, mode: "flex", serviceTier: "priority")?.mode, "flex")
    }

    func testStandardAndUnknownTiersAreListPrice() throws {
        let cat = try catalog()
        let usage = short
        for tier in ["default", "auto", "standard", "on_demand", "scale", ""] {
            let c = try XCTUnwrap(cat.cost(model: "openai:gpt-5.6", usage: usage, serviceTier: tier))
            close(c.totalUSD, 3.5)
            XCTAssertNil(c.mode, tier)
        }
        XCTAssertNil(cat.cost(model: "openai:gpt-5.6", usage: usage, mode: "turbo")?.mode)
        close(cat.cost(model: "openai:gpt-4o", usage: usage, serviceTier: "priority")?.totalUSD, 1.25)
    }

    func testModeWithNoPrice() throws {
        let cat = try catalog()
        for (mode, tier) in [("pro", nil), (nil, "ultrafast")] as [(String?, String?)] {
            let c = try XCTUnwrap(
                cat.cost(model: "openai:gpt-5.6", usage: TokenBuckets(input: million), mode: mode, serviceTier: tier))
            XCTAssertNil(c.totalUSD)
            XCTAssertNil(c.inputUSD)
            XCTAssertEqual(c.mode, mode ?? tier)
        }
    }

    func testLongContextTierScalesModePrice() throws {
        let m = try XCTUnwrap(catalog().model("openai:gpt-5.6"))
        let usage = TokenBuckets(input: 300_000, output: million)
        // List tier: 10 input, 45 output. fast is 10 and 60, raised 2x and 1.5x.
        close(m.cost(usage)?.totalUSD, 3 + 45)
        close(m.cost(usage, mode: "fast")?.totalUSD, 6 + 90)
        close(m.cost(usage, mode: "flex")?.totalUSD, 1.5 + 22.5)
        close(m.cost(TokenBuckets(input: 200_000), mode: "fast")?.totalUSD, 2)
    }

    func testModeAudioScalesModelAudio() {
        let m = ModelInfo(
            provider: "acme", model: "voice", pricing: Pricing(input: 4, output: 16, inputAudio: 32),
            modes: ["flex": ModelMode(pricing: Pricing(input: 2, output: 8))])
        let c = m.cost(TokenBuckets(input: million, inputAudio: million), mode: "flex")
        close(c?.inputAudioUSD, 16)
    }

    func testCustomModesMatchInAnyCase() {
        let m = ModelInfo(
            provider: "acme", model: "m", pricing: Pricing(input: 1, output: 1),
            modes: ["Fast": ModelMode(serviceTier: "Priority", pricing: Pricing(input: 2, output: 2))])
        XCTAssertEqual(m.cost(TokenBuckets(input: million), serviceTier: "priority")?.mode, "fast")
        close(m.cost(TokenBuckets(input: million), mode: "fast")?.totalUSD, 2)
        let c = Catalog(models: [m])
        XCTAssertEqual(c.model("acme:m")?.modes.keys.sorted(), ["fast"])
    }

    func testModesCodable() throws {
        let m = try XCTUnwrap(catalog().model("openai:gpt-5.6"))
        XCTAssertEqual(try JSONDecoder().decode(ModelInfo.self, from: JSONEncoder().encode(m)), m)
        let raw = #"{"provider":"a","model":"b","limits":{}}"#
        XCTAssertEqual(try JSONDecoder().decode(ModelInfo.self, from: Data(raw.utf8)).modes, [:])
    }

    func testModeNames() {
        XCTAssertTrue(Catalog.isModeName("fast"))
        XCTAssertTrue(Catalog.isModeName("on_demand-2.1"))
        XCTAssertFalse(Catalog.isModeName(""))
        XCTAssertFalse(Catalog.isModeName("-x"))
        XCTAssertFalse(Catalog.isModeName("bad name"))
        XCTAssertFalse(Catalog.isModeName(String(repeating: "a", count: 33)))
        XCTAssertFalse(Catalog.isModeName("é"))
        XCTAssertTrue(Catalog.modes(from: .array([.object([:])])).isEmpty)
    }
}
