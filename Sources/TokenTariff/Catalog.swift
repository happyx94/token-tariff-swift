import Foundation

/// A set of models and prices, usually decoded from the models.dev API.
///
/// ```swift
/// let catalog = try Catalog(modelsDevJSON: data)
/// catalog.model("anthropic/claude-haiku-4.5")?.pricing?.input // 1.0
/// ```
public struct Catalog: Sendable {
    /// Models by provider id, then model id. All ids are lowercased.
    public let providers: [String: [String: ModelInfo]]
    private let order: [String]
    private let byModel: [String: ModelInfo]

    /// Builds a catalog from your own models. A later model with the same id replaces an earlier one.
    public init(models: [ModelInfo]) {
        var providers: [String: [String: ModelInfo]] = [:]
        for m in models {
            let m = ModelInfo(
                provider: m.provider, model: m.model, name: m.name, limits: m.limits, pricing: m.pricing, modes: m.modes,
                status: m.status)
            providers[m.provider, default: [:]][m.model] = m
        }
        self.init(providers: providers)
    }

    /// Decodes the models.dev API response (`https://models.dev/api.json`), or a single provider entry from it.
    public init(modelsDevJSON data: Data) throws {
        try self.init(modelsDev: RawJSON(data: data))
    }

    /// Converts already decoded models.dev JSON, or a single provider entry from it.
    public init(modelsDev json: RawJSON) throws {
        guard let root = json.object else { throw CatalogError.notAnObject }
        var entries: [(String, [String: RawJSON])] = []
        if let models = root["models"]?.object {
            entries.append((root["id"]?.string ?? "unknown", models))
        } else {
            for (key, value) in root {
                if let models = value["models"]?.object { entries.append((key, models)) }
            }
        }
        if entries.isEmpty { throw CatalogError.noProviders }
        var providers: [String: [String: ModelInfo]] = [:]
        for (key, models) in entries {
            let pid = key.lowercased()
            var out: [String: ModelInfo] = [:]
            for (mid, m) in models where m.object != nil {
                let id = mid.lowercased()
                out[id] = Self.model(provider: pid, id: id, from: m)
            }
            providers[pid] = out
        }
        self.init(providers: providers)
    }

    private init(providers: [String: [String: ModelInfo]]) {
        self.providers = providers
        order = providers.keys.sorted { a, b in
            let ra = Self.rank(a), rb = Self.rank(b)
            return ra != rb ? ra < rb : a < b
        }
        var byModel: [String: ModelInfo] = [:]
        for p in order {
            for (mid, info) in providers[p] ?? [:] where byModel[mid] == nil { byModel[mid] = info }
        }
        self.byModel = byModel
    }

    /// Every model, first-party providers first.
    public var models: [ModelInfo] {
        order.flatMap { p in (providers[p] ?? [:]).keys.sorted().compactMap { providers[p]?[$0] } }
    }

    /// The models of one provider. `provider` can be an alias such as `gemini` or `bedrock`.
    public func models(provider: String) -> [ModelInfo] {
        guard let p = resolveProvider(provider.lowercased()), let models = providers[p] else { return [] }
        return models.keys.sorted().compactMap { models[$0] }
    }

    /// True when the catalog has this provider, aliases included.
    public func hasProvider(_ provider: String) -> Bool {
        resolveProvider(provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) != nil
    }

    /// Finds a model.
    ///
    /// Accepts `provider:model`, `provider/model`, a bare model id, Vercel AI Gateway and OpenRouter ids,
    /// date-suffixed snapshots (`claude-haiku-4-5-20251001`) and `4.5` vs `4-5` spellings.
    /// A bare id prefers first-party providers (OpenAI, Anthropic, Google and so on) over hosts and gateways.
    /// When a provider-qualified id is missing from that provider, the first-party entry for the same model id
    /// is returned, as in token-tariff. Use ``model(provider:model:)`` for a strict lookup.
    public func model(_ id: String) -> ModelInfo? {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if id.isEmpty { return nil }
        if let hit = lookup(id) { return hit }
        // ":free" and ":batch" are their own entries with their own prices, so they are never stripped.
        for suffix in [":nitro", ":floor", ":exacto", ":online"] where id.hasSuffix(suffix) {
            return lookup(String(id.dropLast(suffix.count)))
        }
        return nil
    }

    /// Finds a model in one provider only, with no fallback to other providers.
    public func model(provider: String, model: String) -> ModelInfo? {
        let raw = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let p = resolveProvider(raw)
        // Claude on Vertex is its own models.dev provider, but callers often just say "vertex".
        let vertex = p == "google-vertex" || Self.aliases[raw] == "google-vertex"
        for name in [p, vertex ? "google-vertex-anthropic" : nil].compactMap({ $0 }) {
            guard let models = providers[name] else { continue }
            for v in Self.variants(model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                if let hit = models[v] { return hit }
            }
        }
        return nil
    }

    private func lookup(_ id: String) -> ModelInfo? {
        var provider: String?
        var rest = id
        var prefix = ""
        let sep = id.firstIndex { $0 == ":" || $0 == "/" }
        if let sep, sep > id.startIndex {
            prefix = String(id[..<sep])
            provider = resolveProvider(prefix)
            if provider != nil { rest = String(id[id.index(after: sep)...]) }
        }
        if let provider, let models = providers[provider] {
            for v in Self.variants(rest) {
                if let hit = models[v] { return hit }
            }
        }
        // Gateway ids such as "anthropic/claude-sonnet-4.5".
        if let sep, sep > id.startIndex {
            let tail = String(id[id.index(after: sep)...])
            for g in Self.gateways {
                guard let models = providers[g] else { continue }
                for v in Self.variants(tail) {
                    if let hit = models["\(prefix)/\(v)"] { return hit }
                }
            }
        }
        for t in rest == id ? [id] : [rest, id] {
            for v in Self.variants(t) {
                if let hit = byModel[v] { return hit }
            }
        }
        return nil
    }

    /// The provider an id names before its first `:` or `/`, if it names one this catalog has or one of the
    /// well-known providers and their aliases. Nil for bare ids and prefixes like Gemini's `models/`.
    func requestedProvider(_ id: String) -> String? {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let sep = id.firstIndex(where: { $0 == ":" || $0 == "/" }), sep > id.startIndex else { return nil }
        let prefix = String(id[..<sep])
        if let p = resolveProvider(prefix) { return p }
        if let a = Self.aliases[prefix] { return a }
        return Self.priority.contains(prefix) || Self.gateways.contains(prefix) ? prefix : nil
    }

    private func resolveProvider(_ raw: String) -> String? {
        var p = raw
        while true {
            for cand in [p, Self.aliases[p], p.replacingOccurrences(of: ".", with: "-")].compactMap({ $0 }) {
                if providers[cand] != nil { return cand }
                if let a = Self.aliases[cand], providers[a] != nil { return a }
            }
            guard let dot = p.lastIndex(of: "."), dot > p.startIndex else { return nil }
            p = String(p[..<dot])
        }
    }
}

/// Errors from decoding models.dev data.
public enum CatalogError: Error, Equatable {
    /// The JSON is not an object.
    case notAnObject
    /// The JSON has no provider with a `models` object.
    case noProviders
}

extension Catalog {
    static let priority = [
        "openai", "anthropic", "google", "xai", "mistral", "deepseek", "cohere", "perplexity", "moonshotai",
        "alibaba", "zai", "minimax", "meta", "inception", "google-vertex", "google-vertex-anthropic",
        "amazon-bedrock", "azure",
    ]

    /// Gateways key models as "vendor/model"; they are searched last.
    static let gateways = ["vercel", "openrouter"]

    static let aliases: [String: String] = [
        "gemini": "google", "google-ai": "google", "google-genai": "google", "google.generative-ai": "google",
        "vertex": "google-vertex", "vertex-ai": "google-vertex", "google.vertex": "google-vertex",
        "google.vertex.anthropic": "google-vertex-anthropic", "vertex-anthropic": "google-vertex-anthropic",
        "vertexanthropic": "google-vertex-anthropic",
        "bedrock": "amazon-bedrock", "aws-bedrock": "amazon-bedrock", "aws": "amazon-bedrock",
        "x-ai": "xai", "grok": "xai", "mistralai": "mistral", "together": "togetherai", "together-ai": "togetherai",
        "fireworks": "fireworks-ai", "fireworksai": "fireworks-ai", "moonshot": "moonshotai", "qwen": "alibaba",
        "dashscope": "alibaba", "z-ai": "zai", "zhipu": "zai", "azure-openai": "azure", "meta-llama": "meta",
        "gateway": "vercel", "ai-gateway": "vercel", "vercel-ai-gateway": "vercel", "hf": "huggingface",
    ]

    static func rank(_ p: String) -> Int {
        if let i = priority.firstIndex(of: p) { return i }
        return gateways.contains(p) ? 10_000 : 1_000
    }

    static func variants(_ m: String) -> [String] {
        var out: [String] = []
        func add(_ x: String) { if !x.isEmpty && !out.contains(x) { out.append(x) } }
        var bases = [m]
        if m.hasPrefix("models/") { bases.append(String(m.dropFirst("models/".count))) }
        for b in bases {
            add(b)
            add(dotToDash(b))
            add(dashToDot(b))
        }
        for b in bases {
            let s = stripVersionSuffix(b)
            if s != b {
                add(s)
                add(dotToDash(s))
                add(dashToDot(s))
            }
        }
        return out
    }

    /// "4.5" -> "4-5": a dot between two digits.
    static func dotToDash(_ s: String) -> String {
        replaceBetweenDigits(s, ".", "-", singleDigitAfter: false)
    }

    /// "4-5" -> "4.5": a dash between a digit and a single digit, so dates stay as they are.
    static func dashToDot(_ s: String) -> String {
        replaceBetweenDigits(s, "-", ".", singleDigitAfter: true)
    }

    /// Replaces `from` between two digits, left to right, the way a global regex like `/(\d)\.(\d)/g` does:
    /// a digit used as the right side of one match can't be the left side of the next.
    private static func replaceBetweenDigits(_ s: String, _ from: Character, _ to: Character, singleDigitAfter: Bool) -> String {
        var c = Array(s)
        var i = 1
        while i + 1 < c.count {
            if c[i] == from && c[i - 1].isASCIIDigit && c[i + 1].isASCIIDigit
                && (!singleDigitAfter || i + 2 >= c.count || !c[i + 2].isASCIIDigit)
            {
                c[i] = to
                i += 3
            } else {
                i += 1
            }
        }
        return String(c)
    }

    /// Drops "-20251001", "-2025-10-01", "@20251001" and "-latest".
    static func stripVersionSuffix(_ s: String) -> String {
        let c = Array(s)
        func digits(_ r: Range<Int>) -> Bool { r.allSatisfy { c[$0].isASCIIDigit } }
        let n = c.count
        if n >= 9, c[n - 9] == "-" || c[n - 9] == "@", digits(n - 8 ..< n) { return String(c[..<(n - 9)]) }
        if n >= 11, c[n - 11] == "-", digits(n - 10 ..< n - 6), c[n - 6] == "-", digits(n - 5 ..< n - 3),
            c[n - 3] == "-", digits(n - 2 ..< n)
        {
            return String(c[..<(n - 11)])
        }
        if s.hasSuffix("-latest") { return String(s.dropLast(7)) }
        return s
    }

    static func model(provider: String, id: String, from m: RawJSON) -> ModelInfo {
        let limit = m["limit"]
        func int(_ v: RawJSON?) -> Int? {
            guard let n = v?.number, n.isFinite, n >= 0, n <= Double(Int.max / 2) else { return nil }
            return Int(n)
        }
        return ModelInfo(
            provider: provider,
            model: id,
            name: m["name"]?.string,
            limits: ModelLimits(context: int(limit?["context"]), input: int(limit?["input"]), output: int(limit?["output"])),
            pricing: pricing(from: m["cost"]),
            modes: modes(from: m["experimental"]?["modes"]),
            status: m["status"]?.string
        )
    }

    /// models.dev's experimental per-model modes. Names are short lowercase words; anything else is skipped.
    static func modes(from raw: RawJSON?) -> [String: ModelMode] {
        guard let entries = raw?.object else { return [:] }
        var out: [String: ModelMode] = [:]
        for (key, v) in entries where v.object != nil {
            let name = key.lowercased()
            guard isModeName(name) else { continue }
            let body = v["provider"]?["body"]
            let tier = (body?["service_tier"] ?? body?["additionalModelRequestFields"]?["service_tier"])?.string?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var price: Pricing?
            if let cost = v["cost"] {
                // A listed price that makes no sense drops the mode, rather than keeping it as unpriced.
                guard cost.object != nil else { continue }
                if let p = pricing(from: cost) {
                    let values = [p.input, p.output, p.cacheRead, p.cacheWrite, p.reasoning, p.inputAudio, p.outputAudio]
                    if values.contains(where: { ($0 ?? 0) < 0 }) { continue }
                    if p.input != nil || p.output != nil { price = p }
                }
            }
            out[name] = ModelMode(serviceTier: tier?.isEmpty == false ? tier : nil, pricing: price)
        }
        return out
    }

    /// 1 to 32 characters of a-z, 0-9, `.`, `_` or `-`, starting with a letter or digit.
    static func isModeName(_ s: String) -> Bool {
        guard let first = s.first, s.count <= 32, first.isASCII, first.isLetter || first.isNumber else { return false }
        return s.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-") }
    }

    static func pricing(from cost: RawJSON?) -> Pricing? {
        guard let cost, cost.object != nil else { return nil }
        func price(_ v: RawJSON?) -> Double? {
            guard let n = v?.number, n.isFinite else { return nil }
            return n
        }
        var p = Pricing(
            input: price(cost["input"]), output: price(cost["output"]), cacheRead: price(cost["cache_read"]),
            cacheWrite: price(cost["cache_write"]), reasoning: price(cost["reasoning"]),
            inputAudio: price(cost["input_audio"]), outputAudio: price(cost["output_audio"])
        )
        var tiers: [PriceTier] = []
        if let list = cost["tiers"]?.array {
            for t in list {
                guard t["tier"]?["type"]?.string == "context", let size = t["tier"]?["size"]?.number, size.isFinite,
                    size >= 0, size <= Double(Int.max / 2)
                else { continue }
                tiers.append(
                    PriceTier(
                        above: Int(size), input: price(t["input"]), output: price(t["output"]),
                        cacheRead: price(t["cache_read"]), cacheWrite: price(t["cache_write"]),
                        reasoning: price(t["reasoning"]), inputAudio: price(t["input_audio"]),
                        outputAudio: price(t["output_audio"])
                    )
                )
            }
        } else if let o = cost["context_over_200k"], o.object != nil {
            tiers.append(
                PriceTier(
                    above: 200_000, input: price(o["input"]), output: price(o["output"]),
                    cacheRead: price(o["cache_read"]), cacheWrite: price(o["cache_write"])
                )
            )
        }
        p.tiers = tiers.sorted { $0.above < $1.above }
        p.multipliers = PriceMultiplier.parse(cost["multipliers"])
        if p == Pricing() { return nil }
        return p
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
