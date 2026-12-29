import Foundation
import XCTest

@testable import TokenTariff

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

final class FetchTests: XCTestCase {
    let url = URL(string: "https://models.example.com/api.json")!

    func loader(status: Int, body: Data, calls: Counter? = nil) -> ModelsDev.Loader {
        let url = self.url
        return { req in
            calls?.bump()
            XCTAssertEqual(req.url, url)
            XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/json")
            return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func failing(calls: Counter? = nil) -> ModelsDev.Loader {
        { _ in
            calls?.bump()
            throw URLError(.notConnectedToInternet)
        }
    }

    func tempFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tt-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("sub/models-dev.json")
    }

    func testFetch() async throws {
        let c = try await ModelsDev.fetch(url: url, loader: loader(status: 200, body: fixtureData))
        XCTAssertNotNil(c.model("openai:gpt-4o"))
    }

    func testFetchErrors() async {
        do {
            _ = try await ModelsDev.fetch(url: url, loader: loader(status: 503, body: Data()))
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? ModelsDev.FetchError, .status(503))
        }
        do {
            _ = try await ModelsDev.fetch(url: url, maxBytes: 10, loader: loader(status: 200, body: fixtureData))
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? ModelsDev.FetchError, .tooLarge(fixtureData.count))
        }
        do {
            _ = try await ModelsDev.fetch(url: url, loader: loader(status: 200, body: Data("[]".utf8)))
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? CatalogError, .notAnObject)
        }
    }

    func testLoadWritesAndReusesCache() async throws {
        let file = try tempFile()
        let calls = Counter()
        let first = try await ModelsDev.load(cacheFile: file, url: url, loader: loader(status: 200, body: fixtureData, calls: calls))
        XCTAssertFalse(first.fromCache)
        XCTAssertFalse(first.isStale)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        let second = try await ModelsDev.load(cacheFile: file, url: url, loader: failing(calls: calls))
        XCTAssertTrue(second.fromCache)
        XCTAssertFalse(second.isStale)
        XCTAssertNotNil(second.catalog.model("claude-haiku-4-5"))
        XCTAssertEqual(calls.value, 1)
    }

    func testLoadRefreshesOldCache() async throws {
        let file = try tempFile()
        let calls = Counter()
        _ = try await ModelsDev.load(cacheFile: file, url: url, loader: loader(status: 200, body: fixtureData, calls: calls))
        let later = Date().addingTimeInterval(2 * 24 * 60 * 60)
        let refreshed = try await ModelsDev.load(cacheFile: file, url: url, loader: loader(status: 200, body: fixtureData, calls: calls), now: later)
        XCTAssertFalse(refreshed.fromCache)
        XCTAssertEqual(refreshed.fetchedAt, later)
        XCTAssertEqual(calls.value, 2)
    }

    func testLoadFallsBackToStaleCache() async throws {
        let file = try tempFile()
        _ = try await ModelsDev.load(cacheFile: file, url: url, loader: loader(status: 200, body: fixtureData))
        let later = Date().addingTimeInterval(2 * 24 * 60 * 60)
        let stale = try await ModelsDev.load(cacheFile: file, url: url, loader: failing(), now: later)
        XCTAssertTrue(stale.fromCache)
        XCTAssertTrue(stale.isStale)
        XCTAssertEqual((stale.refreshError as? URLError)?.code, .notConnectedToInternet)
        XCTAssertNotNil(stale.catalog.model("openai:gpt-4o"))
    }

    func testCancellationIsNotStale() async throws {
        let file = try tempFile()
        _ = try await ModelsDev.load(cacheFile: file, url: url, loader: loader(status: 200, body: fixtureData))
        let later = Date().addingTimeInterval(2 * 24 * 60 * 60)
        do {
            _ = try await ModelsDev.load(cacheFile: file, url: url, loader: { _ in throw CancellationError() }, now: later)
            XCTFail("no error")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testContentLengthChecked() async {
        let url = self.url
        let loader: ModelsDev.Loader = { _ in
            (Data(), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Length": "999"])!)
        }
        do {
            _ = try await ModelsDev.fetch(url: url, maxBytes: 10, loader: loader)
            XCTFail("no error")
        } catch {
            XCTAssertEqual(error as? ModelsDev.FetchError, .tooLarge(999))
        }
    }

    func testLoadWithoutCacheThrows() async throws {
        let file = try tempFile()
        do {
            _ = try await ModelsDev.load(cacheFile: file, url: url, loader: failing())
            XCTFail("no error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    func testBrokenCacheIsReplaced() async throws {
        let file = try tempFile()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: file)
        let loaded = try await ModelsDev.load(cacheFile: file, url: url, loader: loader(status: 200, body: fixtureData))
        XCTAssertFalse(loaded.fromCache)
        XCTAssertNoThrow(try Catalog(modelsDevJSON: Data(contentsOf: file)))
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func bump() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}
