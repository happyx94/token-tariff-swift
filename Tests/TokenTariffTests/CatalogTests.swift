import Foundation
import XCTest

@testable import TokenTariff

final class CatalogTests: XCTestCase {
    func catalog() throws -> Catalog { try Catalog(modelsDevJSON: fixtureData) }

    func testDecodesModelsDev() throws {
        let c = try catalog()
        let m = try XCTUnwrap(c.model("openai:gpt-4o"))
        XCTAssertEqual(m.id, "openai:gpt-4o")
        XCTAssertEqual(m.name, "GPT-4o")
        XCTAssertEqual(m.status, "deprecated")
        XCTAssertEqual(m.limits, ModelLimits(context: 128000, output: 16384))
        XCTAssertEqual(m.pricing, Pricing(input: 2.5, output: 10, cacheRead: 1.25))
        XCTAssertNil(c.model("openai:free-thing")?.pricing)
        XCTAssertEqual(c.providers.count, 6)
    }

    func testTiersWinOverContextOver200k() throws {
        let p = try XCTUnwrap(catalog().model("openai:gpt-5.6")?.pricing)
        XCTAssertEqual(p.tiers, [PriceTier(above: 272000, input: 10, output: 45, cacheRead: 1, cacheWrite: 12.5)])
        let old = try XCTUnwrap(catalog().model("google:gemini-old-tiers")?.pricing)
        XCTAssertEqual(old.tiers, [PriceTier(above: 200_000, input: 2.5, output: 15)])
    }

    func testLookupSpellings() throws {
        let c = try catalog()
        XCTAssertEqual(c.model("anthropic/claude-haiku-4.5")?.id, "anthropic:claude-haiku-4-5")
        XCTAssertEqual(c.model("claude-haiku-4-5-20251001")?.id, "anthropic:claude-haiku-4-5")
        XCTAssertEqual(c.model("claude-haiku-4-5-2025-10-01")?.id, "anthropic:claude-haiku-4-5")
        XCTAssertEqual(c.model("  Claude-Haiku-4.5  ")?.id, "anthropic:claude-haiku-4-5")
        XCTAssertEqual(c.model("models/gemini-2.5-flash-lite")?.id, "google:gemini-2.5-flash-lite")
        XCTAssertEqual(c.model("gemini:gemini-2.5-flash-lite")?.id, "google:gemini-2.5-flash-lite")
        XCTAssertNil(c.model(""))
        XCTAssertNil(c.model("nope:nothing"))
    }

    func testBareIdPrefersFirstParty() throws {
        XCTAssertEqual(try catalog().model("gpt-4o")?.provider, "openai")
        XCTAssertEqual(try catalog().model("together:gpt-4o")?.provider, "togetherai")
    }

    func testGatewayIds() throws {
        let c = try catalog()
        XCTAssertEqual(c.model("openai/gpt-realtime-2")?.id, "vercel:openai/gpt-realtime-2")
        XCTAssertEqual(c.model("vercel:openai/gpt-realtime-2")?.id, "vercel:openai/gpt-realtime-2")
        // Known first-party ids still go to the provider.
        XCTAssertEqual(c.model("openai/gpt-4o")?.id, "openai:gpt-4o")
    }

    func testRoutingSuffixStripped() throws {
        XCTAssertEqual(try catalog().model("openai/gpt-4o:nitro")?.id, "openai:gpt-4o")
        XCTAssertNil(try catalog().model("openai/gpt-4o:free"))
    }

    func testProviderOnlyLookup() throws {
        let c = try catalog()
        XCTAssertEqual(c.model(provider: "together", model: "gpt-4o")?.provider, "togetherai")
        XCTAssertNil(c.model(provider: "anthropic", model: "gpt-4o"))
        XCTAssertEqual(c.model(provider: "vertex", model: "claude-haiku-4-5@20251001")?.provider, "google-vertex-anthropic")
        XCTAssertTrue(c.hasProvider("Gemini"))
        XCTAssertTrue(c.hasProvider("google.generative-ai"))
        XCTAssertFalse(c.hasProvider("nope"))
        XCTAssertEqual(c.models(provider: "openai").map(\.model), ["free-thing", "gpt-4o", "gpt-5.6"])
        XCTAssertEqual(c.models.first?.provider, "openai")
        XCTAssertEqual(c.models.count, 10)
    }

    func testSingleProviderEntry() throws {
        let json = #"{"id":"Acme","models":{"Big-1":{"cost":{"input":1,"output":2}}}}"#
        let c = try Catalog(modelsDevJSON: Data(json.utf8))
        XCTAssertEqual(c.model("acme:big-1")?.pricing?.output, 2)
    }

    func testBadInput() {
        XCTAssertThrowsError(try Catalog(modelsDevJSON: Data("[1]".utf8))) {
            XCTAssertEqual($0 as? CatalogError, .notAnObject)
        }
        XCTAssertThrowsError(try Catalog(modelsDevJSON: Data(#"{"a":1}"#.utf8))) {
            XCTAssertEqual($0 as? CatalogError, .noProviders)
        }
        XCTAssertThrowsError(try Catalog(modelsDevJSON: Data("not json".utf8)))
    }

    func testOddNumbersIgnored() throws {
        let json = #"{"p":{"models":{"m":{"cost":{"input":"3","output":2,"tiers":[{"input":1,"tier":{"type":"context","size":-5}}]},"limit":{"context":1e300}}}}}"#
        let m = try XCTUnwrap(Catalog(modelsDevJSON: Data(json.utf8)).model("p:m"))
        XCTAssertNil(m.pricing?.input)
        XCTAssertEqual(m.pricing?.output, 2)
        XCTAssertEqual(m.pricing?.tiers, [])
        XCTAssertNil(m.limits.context)
    }

    func testCustomModels() {
        let c = Catalog(models: [
            ModelInfo(provider: "Mine", model: "Local-1", pricing: Pricing(input: 0, output: 0)),
            ModelInfo(provider: "mine", model: "local-1", pricing: Pricing(input: 1, output: 1)),
        ])
        XCTAssertEqual(c.model("mine:local-1")?.pricing?.input, 1)
    }

    func testIdsWithNewlines() throws {
        XCTAssertEqual(try catalog().model("openai:gpt-4o\n")?.id, "openai:gpt-4o")
        XCTAssertTrue(try catalog().hasProvider("openai\r\n"))
    }

    func testModelInfoCodable() throws {
        let m = try XCTUnwrap(catalog().model("openai:gpt-5.6"))
        XCTAssertEqual(try JSONDecoder().decode(ModelInfo.self, from: JSONEncoder().encode(m)), m)
        let raw = #"{"provider":"OpenAI","model":"X-1","limits":{"context":-1,"output":5},"pricing":{"input":1,"tiers":[{"above":9,"input":3},{"above":2,"input":2}]}}"#
        let d = try JSONDecoder().decode(ModelInfo.self, from: Data(raw.utf8))
        XCTAssertEqual(d.id, "openai:x-1")
        XCTAssertNil(d.limits.context)
        XCTAssertEqual(d.limits.output, 5)
        XCTAssertEqual(d.pricing?.tiers.map(\.above), [2, 9])
        XCTAssertEqual(try JSONDecoder().decode(Pricing.self, from: Data(#"{"input":1}"#.utf8)), Pricing(input: 1))
    }

    func testSpellingHelpers() {
        XCTAssertEqual(Catalog.dotToDash("gpt-4.1"), "gpt-4-1")
        XCTAssertEqual(Catalog.dashToDot("claude-3-5-sonnet-20241022"), "claude-3.5-sonnet-20241022")
        XCTAssertEqual(Catalog.dashToDot("x-2025-10"), "x-2025-10")
        // Same as a global regex: a digit is used by one match only.
        XCTAssertEqual(Catalog.dotToDash("llama-3.1.2"), "llama-3-1.2")
        XCTAssertEqual(Catalog.dashToDot("x-4-5-6"), "x-4.5-6")
        XCTAssertEqual(Catalog.dashToDot("x-4-5"), "x-4.5")
        XCTAssertEqual(Catalog.dotToDash("."), ".")
        XCTAssertEqual(Catalog.stripVersionSuffix("a-20251001"), "a")
        XCTAssertEqual(Catalog.stripVersionSuffix("a@20251001"), "a")
        XCTAssertEqual(Catalog.stripVersionSuffix("a-2025-10-01"), "a")
        XCTAssertEqual(Catalog.stripVersionSuffix("a-latest"), "a")
        XCTAssertEqual(Catalog.stripVersionSuffix("a-1234567"), "a-1234567")
        XCTAssertEqual(Catalog.stripVersionSuffix(""), "")
    }
}
