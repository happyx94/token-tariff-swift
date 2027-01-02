import XCTest

@testable import TokenTariff

private let g4 = Pricing(input: 3, output: 15, cacheRead: 0.15)

final class GeminiWriteTests: XCTestCase {
    let million = 1_000_000

    let catalog = Catalog(models: [
        ModelInfo(
            provider: "google", model: "gemini-4-neon", pricing: g4,
            modes: ["flex": ModelMode(serviceTier: "flex", pricing: Pricing(input: 1.5, output: 7.5, cacheRead: 0.075))]),
        ModelInfo(provider: "google", model: "gemini-4-listed", pricing: Pricing(input: 3, output: 15, cacheRead: 0.15, cacheWrite: 3.3)),
        ModelInfo(provider: "google", model: "gemini-3.8-flash", pricing: g4),
        ModelInfo(provider: "google", model: "gemini-helium", pricing: g4),
        ModelInfo(provider: "google-vertex", model: "gemini-4-neon", pricing: g4),
        ModelInfo(provider: "google-vertex", model: "gemini-4-hydrogen", pricing: g4),
        ModelInfo(provider: "google", model: "gemini-4.5-pro", pricing: g4),
        ModelInfo(provider: "google-vertex", model: "gemini-helium", pricing: g4),
        ModelInfo(provider: "google-vertex", model: "gemini-4-carbon", pricing: g4),
        ModelInfo(provider: "openrouter", model: "google/gemini-4-neon", pricing: g4),
    ])

    func close(_ a: Double?, _ b: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let a else { return XCTFail("nil, want \(b)", file: file, line: line) }
        XCTAssertEqual(a, b, accuracy: 1e-9, file: file, line: line)
    }

    func write(_ id: String, serviceTier: String? = nil, batch: Bool = false) -> Cost? {
        catalog.cost(model: id, usage: TokenBuckets(cacheWrite: million), serviceTier: serviceTier, batch: batch)
    }

    func testGemini4WritesCost125xInput() {
        close(write("google:gemini-4-neon")?.cacheWriteUSD, 3.75)
        close(write("google:gemini-4-neon")?.totalUSD, 3.75)
        // The service tier's own input price is the base.
        close(write("google:gemini-4-neon", serviceTier: "flex")?.cacheWriteUSD, 1.875)
        // A listed write price wins.
        close(write("google:gemini-4-listed")?.cacheWriteUSD, 3.3)
        close(write("google:gemini-4.5-pro")?.cacheWriteUSD, 3.75)
        // Reads are unchanged.
        close(catalog.cost(model: "google:gemini-4-neon", usage: TokenBuckets(cacheRead: million))?.cacheReadUSD, 0.15)
    }

    func testBatchKeepsInputPrice() {
        // Batch jobs keep free implicit caching: writes cost the batch input price.
        close(write("google:gemini-4-neon", batch: true)?.cacheWriteUSD, 1.5)
        XCTAssertEqual(write("google-vertex:gemini-4-neon", batch: true), Cost(batch: true))
    }

    func testOnlyGemini4AndVertexListedModels() {
        // Gemini 3 and earlier don't change; Helium isn't called Gemini 4 on Google's own API.
        close(write("google:gemini-3.8-flash")?.cacheWriteUSD, 3)
        close(write("google:gemini-helium")?.cacheWriteUSD, 3)
        // Vertex lists 1.25x for Neon, Hydrogen and Helium, and no write price for Carbon or Argon.
        close(write("google-vertex:gemini-4-neon")?.cacheWriteUSD, 3.75)
        close(write("google-vertex:gemini-4-hydrogen")?.cacheWriteUSD, 3.75)
        close(write("google-vertex:gemini-helium")?.cacheWriteUSD, 3.75)
        close(write("google-vertex:gemini-4-carbon")?.cacheWriteUSD, 3)
        // Other hosts set their own prices.
        close(write("openrouter:google/gemini-4-neon")?.cacheWriteUSD, 3)
    }
}
