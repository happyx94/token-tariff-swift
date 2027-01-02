import Foundation
import XCTest

@testable import TokenTariff

/// Batch cases from token-tariff 0.11.1: a call that ran on another provider must not get the first-party batch price.
final class BatchParityTests: XCTestCase {
    let million = 1_000_000

    // Hosts are listed with another model, so ids naming them resolve and fall back to the first-party entry.
    let catalog = Catalog(models: [
        ModelInfo(provider: "openai", model: "gpt-x", pricing: Pricing(input: 2, output: 10)),
        ModelInfo(provider: "anthropic", model: "claude-x", pricing: Pricing(input: 4, output: 20)),
        ModelInfo(provider: "google", model: "gemini-x", pricing: Pricing(input: 1.5, output: 7.5)),
        ModelInfo(provider: "vercel", model: "openai/gpt-x", pricing: Pricing(input: 2, output: 10)),
        ModelInfo(provider: "amazon-bedrock", model: "other", pricing: Pricing(input: 1, output: 1)),
        ModelInfo(provider: "azure", model: "other", pricing: Pricing(input: 1, output: 1)),
        ModelInfo(provider: "google-vertex", model: "other", pricing: Pricing(input: 1, output: 1)),
        ModelInfo(provider: "togetherai", model: "other", pricing: Pricing(input: 1, output: 1)),
        ModelInfo(provider: "openrouter", model: "other/other", pricing: Pricing(input: 1, output: 1)),
    ])

    let usage = TokenBuckets(input: 1_000_000)

    func close(_ a: Double?, _ b: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nil, want \(b)", file: file, line: line) }
        XCTAssertEqual(a, b, accuracy: 1e-9, file: file, line: line)
    }

    /// The id resolves and has a list price without batch, but gets no total with batch.
    func assertNoBatchTotal(_ id: String, list: Double, file: StaticString = #filePath, line: UInt = #line) {
        close(catalog.cost(model: id, usage: usage)?.totalUSD, list, file: file, line: line)
        XCTAssertEqual(catalog.cost(model: id, usage: usage, batch: true), Cost(batch: true), id, file: file, line: line)
    }

    func testHostNamedInPrefixFallsBackWithoutBatchPrice() {
        for (id, list) in [
            ("bedrock/claude-x", 4.0), ("amazon-bedrock/claude-x", 4), ("aws:claude-x", 4), ("vertex/gemini-x", 1.5),
            ("google-vertex/gemini-x", 1.5), ("vertex/claude-x", 4), ("azure:gpt-x", 2), ("azure-openai/gpt-x", 2),
            ("together:claude-x", 4), ("togetherai/claude-x", 4), ("openrouter:gpt-x", 2),
        ] {
            XCTAssertNotEqual(catalog.model(id)?.provider, nil, id)
            assertNoBatchTotal(id, list: list)
        }
    }

    func testUnknownProviderNameIsNotFound() {
        // Unlike token-tariff, an id prefix the catalog doesn't know isn't stripped, so there is nothing to price.
        for id in ["acme:gpt-x", "acme-cloud/claude-x", "my-proxy:gemini-x", "acme:claude-x@20260101"] {
            XCTAssertNil(catalog.model(id), id)
            XCTAssertNil(catalog.cost(model: id, usage: usage, batch: true), id)
        }
    }

    func testBareVertexSnapshotId() throws {
        for id in ["claude-x@20260101", " CLAUDE-X@20260101 ", "gemini-x@20260101", "models/claude-x@20260101"] {
            assertNoBatchTotal(id, list: id.contains("gemini") ? 1.5 : 4)
        }
        // "@default" isn't stripped, so such ids only resolve on an exact key.
        XCTAssertNil(catalog.model("claude-x@default"))
        // A dash date is the first party's own snapshot id, and a first-party prefix wins over the @date.
        close(catalog.cost(model: "claude-x-20260101", usage: usage, batch: true)?.totalUSD, 2)
        close(catalog.cost(model: "anthropic/claude-x@20260101", usage: usage, batch: true)?.totalUSD, 2)
        // Claude on Vertex keyed by its @date id resolves to the Vertex entry, which Google halves in a batch.
        let fixture = try Catalog(modelsDevJSON: fixtureData)
        XCTAssertEqual(fixture.model("claude-haiku-4-5@20251001")?.provider, "google-vertex-anthropic")
        let c = try XCTUnwrap(fixture.cost(model: "claude-haiku-4-5@20251001", usage: usage, batch: true))
        close(c.totalUSD, Double(usage.input) * 1.1 / 1e6 / 2)
        XCTAssertEqual(c.batch, true)
    }

    func testGatewayRouteIdsStayFirstParty() {
        close(catalog.cost(model: "openai/gpt-x", usage: usage, batch: true)?.totalUSD, 1)
        close(catalog.cost(model: "anthropic/claude-x", usage: usage, batch: true)?.totalUSD, 2)
        close(catalog.cost(model: "google/gemini-x", usage: usage, batch: true)?.totalUSD, 0.75)
        close(catalog.cost(model: "gemini:gemini-x", usage: usage, batch: true)?.totalUSD, 0.75)
        // Priced from the gateway's own entry, which has no batch price.
        assertNoBatchTotal("vercel:openai/gpt-x", list: 2)
    }
}
