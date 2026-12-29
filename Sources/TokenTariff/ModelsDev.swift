import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Loads the catalog from the models.dev API, with an optional file cache.
///
/// ```swift
/// let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
///     .appendingPathComponent("models-dev.json")
/// let loaded = try await ModelsDev.load(cacheFile: cache)
/// let cost = loaded.catalog.cost(model: "openai:gpt-4o", usage: usage)
/// ```
public enum ModelsDev {
    /// The public models.dev API. No key needed.
    public static let defaultURL = URL(string: "https://models.dev/api.json")!

    /// Sends a request and returns the body and response. Defaults to `URLSession.shared`.
    public typealias Loader = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// The catalog and where it came from.
    public struct Loaded: Sendable {
        public var catalog: Catalog
        /// When the data was fetched: `now` for a fresh fetch, the cache file's modification date for cached data.
        public var fetchedAt: Date
        /// True when it came from the cache file.
        public var fromCache: Bool
        /// True when the cache was older than `maxAge` and could not be refreshed. `refreshError` says why.
        public var isStale: Bool
        /// The fetch error that made `load` fall back to a stale cache.
        public var refreshError: (any Error)?

        public init(catalog: Catalog, fetchedAt: Date, fromCache: Bool, isStale: Bool, refreshError: (any Error)? = nil) {
            self.catalog = catalog
            self.fetchedAt = fetchedAt
            self.fromCache = fromCache
            self.isStale = isStale
            self.refreshError = refreshError
        }
    }

    /// Errors from fetching models.dev.
    public enum FetchError: Error, Equatable {
        /// The server answered with a status other than 200.
        case status(Int)
        /// The body is larger than `maxBytes`.
        case tooLarge(Int)
    }

    /// Fetches and decodes the catalog.
    ///
    /// - Parameters:
    ///   - url: Defaults to ``defaultURL``.
    ///   - timeout: Request timeout in seconds.
    ///   - maxBytes: Responses larger than this are refused, by `Content-Length` when the server sends one and
    ///     again after the download. The full API is a few MB.
    ///   - loader: Defaults to `URLSession.shared`.
    public static func fetch(
        url: URL = defaultURL, timeout: TimeInterval = 30, maxBytes: Int = 64 << 20, loader: Loader? = nil
    ) async throws -> Catalog {
        try Catalog(modelsDevJSON: await fetchData(url: url, timeout: timeout, maxBytes: maxBytes, loader: loader))
    }

    /// Fetches the raw API response, checked to decode as a catalog, for example to store it yourself.
    public static func fetchData(
        url: URL = defaultURL, timeout: TimeInterval = 30, maxBytes: Int = 64 << 20, loader: Loader? = nil
    ) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let load = loader ?? { req in try await URLSession.shared.data(for: req) }
        let (data, response) = try await load(req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw FetchError.status(http.statusCode) }
        if response.expectedContentLength > Int64(maxBytes) { throw FetchError.tooLarge(Int(clamping: response.expectedContentLength)) }
        if data.count > maxBytes { throw FetchError.tooLarge(data.count) }
        return data
    }

    /// Returns the cached catalog while it is newer than `maxAge`, else fetches a fresh copy and writes it to `cacheFile`.
    ///
    /// When the fetch fails and a cache file exists, the old data is returned with `isStale` set,
    /// so an app keeps showing costs while offline. With no usable cache the fetch error is thrown.
    /// A cache file that no longer decodes is ignored and replaced. The cache is not keyed by `url`, so use a different
    /// file for each URL. Cancellation is rethrown, never turned into stale data.
    public static func load(
        cacheFile: URL, maxAge: TimeInterval = 24 * 60 * 60, url: URL = defaultURL, timeout: TimeInterval = 30,
        maxBytes: Int = 64 << 20, loader: Loader? = nil, now: Date = Date()
    ) async throws -> Loaded {
        let cached = readCache(cacheFile)
        if let cached, now.timeIntervalSince(cached.date) < maxAge, now >= cached.date {
            return Loaded(catalog: cached.catalog, fetchedAt: cached.date, fromCache: true, isStale: false)
        }
        do {
            let data = try await fetchData(url: url, timeout: timeout, maxBytes: maxBytes, loader: loader)
            let catalog = try Catalog(modelsDevJSON: data)
            try? FileManager.default.createDirectory(
                at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheFile, options: .atomic)
            return Loaded(catalog: catalog, fetchedAt: now, fromCache: false, isStale: false)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
            guard let cached else { throw error }
            return Loaded(catalog: cached.catalog, fetchedAt: cached.date, fromCache: true, isStale: true, refreshError: error)
        }
    }

    private static func readCache(_ file: URL) -> (catalog: Catalog, date: Date)? {
        guard let data = try? Data(contentsOf: file), let catalog = try? Catalog(modelsDevJSON: data),
            let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
            let date = attrs[.modificationDate] as? Date
        else { return nil }
        return (catalog, date)
    }
}
