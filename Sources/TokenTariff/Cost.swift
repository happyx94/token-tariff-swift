import Foundation

/// What a call cost, in USD.
///
/// A field is nil when its tokens have no price. `inputUSD` and `outputUSD` include the audio;
/// `inputAudioUSD` and `outputAudioUSD` say how much of them it was.
public struct Cost: Sendable, Equatable, Codable {
    public var inputUSD: Double?
    public var outputUSD: Double?
    public var reasoningUSD: Double?
    public var cacheReadUSD: Double?
    public var cacheWriteUSD: Double?
    public var inputAudioUSD: Double?
    public var outputAudioUSD: Double?
    /// The sum of the priced parts, or nil when nothing could be priced.
    public var totalUSD: Double?
    /// The mode the call was priced in. When it is set and ``totalUSD`` is nil, the model lists that mode with no
    /// price, so no cost is given rather than a list price that would be wrong. With ``batch`` set too, the mode
    /// can't run in a batch.
    public var mode: String?
    /// True when the call was priced as a batch API call (`batch: true`). When it is set and ``totalUSD`` is nil,
    /// there is no batch price for the provider, or the call also asked for a mode or a non-standard service tier
    /// (listed for the model or not), which don't run in a batch.
    public var batch: Bool?
    /// Set when a price multiplier changed the cost (`at` or `region` matched one, such as DeepSeek's peak hours): the
    /// total divided by what it would have been without multipliers. 2 for a DeepSeek call at peak hours.
    public var multiplier: Double?

    public init(
        inputUSD: Double? = nil, outputUSD: Double? = nil, reasoningUSD: Double? = nil, cacheReadUSD: Double? = nil,
        cacheWriteUSD: Double? = nil, inputAudioUSD: Double? = nil, outputAudioUSD: Double? = nil, totalUSD: Double? = nil,
        mode: String? = nil, batch: Bool? = nil, multiplier: Double? = nil
    ) {
        self.inputUSD = inputUSD
        self.outputUSD = outputUSD
        self.reasoningUSD = reasoningUSD
        self.cacheReadUSD = cacheReadUSD
        self.cacheWriteUSD = cacheWriteUSD
        self.inputAudioUSD = inputAudioUSD
        self.outputAudioUSD = outputAudioUSD
        self.totalUSD = totalUSD
        self.mode = mode
        self.batch = batch
        self.multiplier = multiplier
    }

    /// Every priced part times `k`, with the total worked out again.
    func scaled(by k: Double) -> Cost {
        var c = self
        c.inputUSD = inputUSD.map { $0 * k }
        c.outputUSD = outputUSD.map { $0 * k }
        c.reasoningUSD = reasoningUSD.map { $0 * k }
        c.cacheReadUSD = cacheReadUSD.map { $0 * k }
        c.cacheWriteUSD = cacheWriteUSD.map { $0 * k }
        c.inputAudioUSD = inputAudioUSD.map { $0 * k }
        c.outputAudioUSD = outputAudioUSD.map { $0 * k }
        let parts = [c.inputUSD, c.outputUSD, c.reasoningUSD, c.cacheReadUSD, c.cacheWriteUSD].compactMap { $0 }
        c.totalUSD = parts.isEmpty ? nil : parts.reduce(0, +)
        return c
    }
}

extension Pricing {
    /// These prices with no cache read price, so cache reads cost the input price (long-context tiers included).
    var withoutCacheReadPrice: Pricing {
        var p = self
        p.cacheRead = nil
        p.tiers = tiers.map { t in
            var t = t
            t.cacheRead = nil
            return t
        }
        return p
    }

    /// Whether a cache read price is listed for `usage` (in its long-context tier or at the top level), rather than
    /// cache reads falling back to the input price.
    func listsCacheRead(_ usage: TokenBuckets) -> Bool {
        let prompt = usage.promptTokens
        let t = tiers.filter { prompt > $0.above }.max { $0.above < $1.above }
        return (t?.cacheRead ?? cacheRead) != nil
    }

    /// The cost of `usage` at these prices.
    ///
    /// - Reasoning tokens use the output price unless a reasoning price is listed.
    /// - Cache reads and writes use the input price when no cache price is listed.
    /// - Anthropic 1h cache writes cost 2x input and OpenAI 12h writes 2.5x (input when no write price is listed),
    ///   unless `cacheWrite1h` / `cacheWrite12h` are set.
    /// - A long-context tier applies to the whole call once prompt tokens pass its threshold.
    /// - Audio uses the audio prices when listed, else the text prices. Under a tier with no audio price,
    ///   audio is never priced below that tier's text price.
    public func cost(_ usage: TokenBuckets) -> Cost { cost(usage, writeFactor: 1) }

    /// `cost(_:)` with cache writes that list no price billed at `writeFactor` times the input price.
    func cost(_ usage: TokenBuckets, writeFactor: Double) -> Cost {
        let b = usage
        let prompt = b.promptTokens
        let t = tiers.filter { prompt > $0.above }.max { $0.above < $1.above }
        let input = t?.input ?? self.input
        let output = t?.output ?? self.output
        let reasoningRate = t?.reasoning ?? reasoning ?? output
        let cacheReadRate = t?.cacheRead ?? cacheRead ?? input
        let cacheWriteRate = t?.cacheWrite ?? cacheWrite ?? input.map { $0 * writeFactor }
        let write1hRate = t?.cacheWrite1h ?? cacheWrite1h ?? input.map { $0 * 2 }
        // Models before GPT-5.6 list no write price and have no extra write charge.
        let listsWrite = (t?.cacheWrite ?? cacheWrite) != nil
        let write12hRate = t?.cacheWrite12h ?? cacheWrite12h ?? (listsWrite ? input.map { $0 * 2.5 } : input)
        let inputAudioRate: Double?
        let outputAudioRate: Double?
        if let t {
            inputAudioRate = t.inputAudio ?? Self.maxOf(inputAudio, t.input) ?? input
            outputAudioRate = t.outputAudio ?? Self.maxOf(outputAudio, t.output) ?? output
        } else {
            inputAudioRate = inputAudio ?? input
            outputAudioRate = outputAudio ?? output
        }

        func part(_ tokens: Int, _ rate: Double?) -> Double? {
            guard let rate else { return nil }
            return Double(tokens) * rate / 1_000_000
        }
        let inputAudioUSD = b.inputAudio > 0 ? part(b.inputAudio, inputAudioRate) : nil
        let outputAudioUSD = b.outputAudio > 0 ? part(b.outputAudio, outputAudioRate) : nil
        // Audio is part of input and output: the rest is billed at the text price.
        func mixed(_ tokens: Int, _ audio: Int, _ rate: Double?, _ audioUSD: Double?) -> Double? {
            if audio == 0 { return part(tokens, rate) }
            let text = tokens - audio
            guard let audioUSD else { return nil }
            if text <= 0 { return audioUSD }
            guard let textUSD = part(text, rate) else { return nil }
            return audioUSD + textUSD
        }

        var c = Cost(
            inputUSD: mixed(b.input, b.inputAudio, input, inputAudioUSD),
            outputUSD: mixed(b.output, b.outputAudio, output, outputAudioUSD),
            reasoningUSD: part(b.reasoning, reasoningRate),
            cacheReadUSD: part(b.cacheRead, cacheReadRate),
            cacheWriteUSD: Self.writeCost(b, cacheWriteRate, write1hRate, write12hRate)
        )
        let parts = [c.inputUSD, c.outputUSD, c.reasoningUSD, c.cacheReadUSD, c.cacheWriteUSD].compactMap { $0 }
        c.totalUSD = parts.isEmpty ? nil : parts.reduce(0, +)
        if c.inputUSD != nil { c.inputAudioUSD = inputAudioUSD }
        if c.outputUSD != nil { c.outputAudioUSD = outputAudioUSD }
        return c
    }

    private static func maxOf(_ a: Double?, _ b: Double?) -> Double? {
        guard let a else { return b }
        guard let b else { return a }
        return Swift.max(a, b)
    }

    private static func writeCost(_ b: TokenBuckets, _ short: Double?, _ oneHour: Double?, _ twelveHours: Double?) -> Double? {
        if short == nil && b.cacheWrite1h == 0 && b.cacheWrite12h == 0 { return nil }
        var usd = 0.0
        for (tokens, rate) in [
            (Swift.max(0, b.cacheWrite - b.cacheWrite1h - b.cacheWrite12h), short),
            (b.cacheWrite1h, oneHour ?? short),
            (b.cacheWrite12h, twelveHours ?? short),
        ] where tokens > 0 {
            guard let rate else { return nil }
            usd += Double(tokens) * rate / 1_000_000
        }
        return usd
    }
}

extension ModelInfo {
    /// `service_tier` values that mean the normal price.
    static let standardTiers: Set<String> = ["default", "auto", "standard", "on_demand"]

    /// The mode a call ran in: `mode` by name, else `serviceTier` matched against each mode's
    /// ``ModelMode/serviceTier``, then its name. Nil means the list price: no option, "default" or "auto",
    /// or a name or tier the model has no mode for. `mode` wins over `serviceTier`.
    public func resolveMode(mode: String? = nil, serviceTier: String? = nil) -> (name: String, mode: ModelMode)? {
        if modes.isEmpty { return nil }
        if let m = mode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !m.isEmpty {
            return modes[m].map { (name: m, mode: $0) }
        }
        guard let tier = serviceTier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !tier.isEmpty,
            !Self.standardTiers.contains(tier)
        else { return nil }
        for (name, m) in modes.sorted(by: { $0.key < $1.key }) where m.serviceTier == tier { return (name: name, mode: m) }
        return modes[tier].map { (name: tier, mode: $0) }
    }

    /// Batch API price factor by provider id, from each provider's pricing docs. OpenAI's Batch API, Anthropic's
    /// Message Batches, Gemini's Batch Mode and Mistral's Batch API bill every token at half the standard price, cache
    /// reads and writes included.
    /// On `google`, cache reads on Gemini 2.x, gemini-3-flash-preview and gemini-3.1-pro-preview keep the standard
    /// cache price.
    /// Groq bills every batch token at half the standard price, and its cache discount doesn't stack, so a cached
    /// token in a batch costs half the input price. Scaleway bills Batches API requests at 50% off its standard model
    /// prices.
    /// Gemini on Vertex (`google-vertex`) is halved too, and xAI takes 20% off the models in ``xaiBatchModels``.
    /// Neither is listed here, since both providers also serve models with other batch prices or none.
    public static let batchFactors: [String: Double] = [
        "openai": 0.5, "anthropic": 0.5, "google": 0.5, "mistral": 0.5, "groq": 0.5, "scaleway": 0.5,
    ]

    /// xAI models with a batch discount: 20% off every token type, cached and reasoning tokens included. xAI's
    /// pricing page says models not on its list have no batch discount, so any other xAI model gets a ``Cost`` with
    /// ``Cost/batch`` set and no total.
    public static let xaiBatchModels: Set<String> = [
        "grok-4.7", "grok-4.6", "grok-4.5", "grok-4.3",
        "grok-4.20-multi-agent-0309", "grok-4.20-0309-reasoning", "grok-4.20-0309-non-reasoning",
    ]

    /// Gemini models whose batch cache reads cost the standard cache price, since the batch and cache discounts
    /// don't stack. Google's pricing page lists "Same as Standard" for these, and Gemini 2.x cache hits take
    /// precedence over the batch discount. Gemini 3 and later models halve cache reads in a batch too.
    static let geminiBatchFullCache: Set<String> = [
        "gemini-3-flash-preview", "gemini-3.1-pro-preview", "gemini-3.1-pro-preview-customtools",
        // Priced as gemini-3.1-pro-preview in the data, which is where the alias points today.
        "gemini-pro-latest",
    ]

    private var geminiID: String {
        var id = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if id.hasPrefix("models/") { id.removeFirst("models/".count) }
        return id
    }

    /// A Gemini text model on Vertex, which Google bills at half price in batch mode. Image, embedding and partner
    /// models on Vertex (Claude, Llama, Mistral and others) have their own batch prices, or none.
    var isVertexGeminiText: Bool {
        guard provider == "google-vertex" else { return false }
        let id = geminiID
        guard id.hasPrefix("gemini-") else { return false }
        return !["image", "embedding", "banana", "live", "tts", "transcribe"].contains { id.contains($0) }
    }

    /// Claude models with a batch price on Bedrock, by family. The AWS price list for Bedrock (published 2026-12-22)
    /// has batch input and output prices for these at half the on-demand price, global and regional alike, and no
    /// batch cache prices. Other Claude models on Bedrock have no batch price.
    public static let bedrockClaudeBatchModels: Set<String> = [
        "claude-haiku-4-5", "claude-sonnet-4-5", "claude-sonnet-4-6", "claude-sonnet-5-6",
        "claude-opus-4-5", "claude-opus-4-6", "claude-opus-5", "claude-opus-5-6",
    ]

    /// Claude models with a batch price on Vertex, by family. Google's partner model pricing page lists batch prices
    /// for these at half the standard price, cache writes and hits included. Claude Opus 5.5 is left out: Google lists
    /// its batch input and output at $2.50 and $12.50, not half of $4 and $20, while Anthropic's rate card lists $2
    /// and $10.
    public static let vertexClaudeBatchModels: Set<String> = [
        "claude-haiku-4-5", "claude-haiku-5-5", "claude-sonnet-4-6", "claude-sonnet-5", "claude-sonnet-5-5",
        "claude-sonnet-5-6", "claude-opus-4-5", "claude-opus-4-6", "claude-opus-4-7", "claude-opus-4-8",
        "claude-opus-5", "claude-opus-5-6", "claude-fable-5", "claude-fable-5-1", "claude-fable-5-2",
    ]

    /// Vertex Claude models that Google lists batch input and output prices for, but no batch cache prices.
    static let vertexClaudeBatchNoCache: Set<String> = ["claude-sonnet-5"]

    /// Azure OpenAI models with a batch price. Microsoft's deployment types page puts Global Batch and Data Zone
    /// Batch at 50% less than Global Standard, and the Azure retail price list (read 2027-01-02) has batch meters for
    /// these at half the Global Standard price. Other Azure models have no batch price.
    public static let azureOpenAIBatchModels: Set<String> = [
        "gpt-3.5-turbo-0125", "gpt-4-turbo", "gpt-4o", "gpt-4o-mini", "gpt-4.1", "gpt-4.1-mini", "gpt-4.1-nano",
        "gpt-5", "gpt-5-mini", "gpt-5-nano", "gpt-5.1", "gpt-5.2", "gpt-5.4", "gpt-5.4-mini", "gpt-5.4-nano",
        "gpt-5.4-pro", "gpt-5.5",
    ]

    /// Azure batch models with no half-price batch cache meter: GPT-4.1, GPT-4o and older list none, and GPT-5.4
    /// lists $0.13, not half of $0.25. A batch call with cache reads on these gives no total.
    static let azureBatchNoCache: Set<String> = [
        "gpt-3.5-turbo-0125", "gpt-4-turbo", "gpt-4o", "gpt-4o-mini", "gpt-4.1", "gpt-4.1-mini", "gpt-4.1-nano",
        "gpt-5.4", "gpt-5.4-pro",
    ]

    /// Region factors an Azure batch call is priced at: global (1) and Data Zone (1.1), whose batch meters are 1.1x
    /// global.
    static let azureBatchRegionFactors: Set<Double> = [1, 1.1]

    /// Azure batch models with an APAC Data Zone batch meter. The retail price list (read 2027-01-02, Japan East,
    /// Australia East, Southeast Asia and the other APAC regions) has "GPT 5.1 Batch inp/opt/cd inp Dz" at
    /// $0.75 / $6.00 / $0.075 per 1M, 1.2x the global batch meters. GPT-5.2, GPT-5.4 nano and GPT-5.5 have APAC Data
    /// Zone standard meters but no batch ones, so an APAC batch call on them still gives no total.
    static let azureBatchAPACModels: Set<String> = ["gpt-5.1"]

    /// Azure batch models with no batch meter past their long-context threshold.
    static let azureBatchNoTier: Set<String> = ["gpt-5.4", "gpt-5.4-pro"]

    /// Qwen models with batch inference on Alibaba Cloud Model Studio, by provider id: `alibaba` is Singapore
    /// (international), `alibaba-cn` is Beijing. Alibaba's batch inference page prices input and output at 50% of the
    /// real-time price, and says batch doesn't support context cache, so a batch call with cache tokens gives no total.
    public static let alibabaBatchModels: [String: Set<String>] = [
        "alibaba": ["qwen3.8-max", "qwen-max", "qwen3.7-plus", "qwen-plus", "qwen-flash"],
        "alibaba-cn": [
            "qwen4-max", "qwen3.8-max", "qwen3.7-max", "qwen-max", "qwen-max-latest", "qwen3.7-plus", "qwen3.6-plus",
            "qwen3.5-plus", "qwen-plus", "qwen-plus-latest", "qwen3.8-flash", "qwen3.7-flash", "qwen3.6-flash",
            "qwen3.5-flash", "qwen-flash", "qwen3-vl-plus", "qwen-vl-max-latest", "qwen-vl-plus-latest", "qwen-vl-ocr",
            "qwen3.8-omni-flash", "qwen3.5-omni-plus", "qwen3.5-omni-flash", "qwen3.7-text-embedding",
            "text-embedding-v4",
        ],
    ]

    /// Kimi models with a batch price on Moonshot's API (`moonshotai`, `moonshotai-cn`). Moonshot's BatchJob pricing
    /// page bills batch inference at 60% of the standard price, cache hits and writes included. It also lists the
    /// deprecated K2 models kimi-k2.7-code and kimi-k2.6, with no cache write price.
    public static let moonshotBatchModels: Set<String> = ["kimi-k3", "kimi-k3.1-pro", "kimi-k2.7-code", "kimi-k2.6"]

    /// Kimi K2 models on the batch page, which lists no batch cache write price for them.
    static let moonshotBatchNoWrite: Set<String> = ["kimi-k2.7-code", "kimi-k2.6"]

    private var normalizedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// A Claude family name: `claude-` followed by lowercase letters, digits and dashes, not ending in a dash.
    private static func claudeFamily(_ s: Substring) -> String? {
        guard s.hasPrefix("claude-"), s.count > "claude-".count, !s.hasSuffix("-"),
            s.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" })
        else { return nil }
        return String(s)
    }

    /// A Bedrock model id's Claude family (`us.anthropic.claude-opus-4-6-v1` is `claude-opus-4-6`), or nil.
    var bedrockClaude: String? {
        guard provider == "amazon-bedrock" else { return nil }
        var id = Substring(model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        // An optional region prefix (us., eu., global., ...), then anthropic.
        if let dot = id.firstIndex(of: "."), id[..<dot] != "anthropic" {
            let prefix = id[..<dot]
            guard (2...6).contains(prefix.count), prefix.allSatisfy({ ("a"..."z").contains($0) }) else { return nil }
            id = id[id.index(after: dot)...]
        }
        guard id.hasPrefix("anthropic.") else { return nil }
        id = id.dropFirst("anthropic.".count)
        // A -v1 or -v1:0 version suffix.
        if let r = id.range(of: "-v", options: .backwards) {
            let rest = id[r.upperBound...]
            let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
            if (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
                id = id[..<r.lowerBound]
            }
        }
        // A -YYYYMMDD snapshot date.
        if id.count > 9, let dash = id.index(id.endIndex, offsetBy: -9, limitedBy: id.startIndex), id[dash] == "-",
            id[id.index(after: dash)...].allSatisfy(\.isNumber)
        {
            id = id[..<dash]
        }
        return Self.claudeFamily(id)
    }

    /// A Vertex model id's Claude family (`claude-opus-5@default` is `claude-opus-5`), or nil.
    var vertexClaude: String? {
        guard provider == "google-vertex" || provider == "google-vertex-anthropic" else { return nil }
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let family = id.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        return Self.claudeFamily(family)
    }

    /// Gemini models on Vertex that list a cache write price (1.25x input) from Jan 12, 2027. Carbon and Argon list
    /// none there.
    static let vertexPaidWrites: Set<String> = [
        "gemini-4-neon", "gemini-4-neon-cyber-permissive", "gemini-4-hydrogen", "gemini-helium",
        "gemini-helium-cyber-permissive", "gemini-titanium",
    ]

    /// Whether cache writes with no listed price cost 1.25x the input price. From Jan 12, 2027 Google bills cache
    /// writes on all Gemini 4 models on the Gemini API at 1.25x the service tier's base input rate. Vertex lists the
    /// same write price for the models in ``vertexPaidWrites``. Batch jobs are left out: they keep free implicit
    /// caching with no write charge for now.
    var paysGeminiWrites: Bool {
        if provider == "google" {
            let id = geminiID
            return id == "gemini-4" || id.hasPrefix("gemini-4-") || id.hasPrefix("gemini-4.")
        }
        return provider == "google-vertex" && Self.vertexPaidWrites.contains(geminiID)
    }

    /// The batch factor for this model, or nil when there is no batch price for it.
    var batchFactor: Double? {
        if let f = Self.batchFactors[provider] { return f }
        if provider == "xai" {
            return Self.xaiBatchModels.contains(model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                ? 0.8 : nil
        }
        if let family = bedrockClaude { return Self.bedrockClaudeBatchModels.contains(family) ? 0.5 : nil }
        if let family = vertexClaude { return Self.vertexClaudeBatchModels.contains(family) ? 0.5 : nil }
        if provider == "azure" { return Self.azureOpenAIBatchModels.contains(normalizedModel) ? 0.5 : nil }
        if let ids = Self.alibabaBatchModels[provider] { return ids.contains(normalizedModel) ? 0.5 : nil }
        if provider == "moonshotai" || provider == "moonshotai-cn" {
            return Self.moonshotBatchModels.contains(normalizedModel) ? 0.6 : nil
        }
        return isVertexGeminiText ? 0.5 : nil
    }

    /// A batch call with no listed price for its cache tokens or context length. Azure has no half-price batch cache
    /// meter for the models in ``azureBatchNoCache`` and no long-context batch meter for GPT-5.4, and Alibaba's batch
    /// inference doesn't support context cache. For Claude: Bedrock lists no batch cache prices,
    /// Google lists none for Claude Sonnet 5 on Vertex, and neither lists a batch price past a long-context tier
    /// (Google's Vertex Claude batch rows cover only the first one, such as Claude Haiku 5.5 up to 100K input
    /// tokens), so any active tier gives no total.
    func claudeBatchGap(_ usage: TokenBuckets) -> Bool {
        let cache = usage.cacheRead > 0 || usage.cacheWrite > 0
        let prompt = usage.promptTokens
        let longContext = (pricing?.tiers ?? []).contains { prompt > $0.above }
        if provider == "azure" {
            let id = normalizedModel
            return (usage.cacheRead > 0 && Self.azureBatchNoCache.contains(id))
                || (longContext && Self.azureBatchNoTier.contains(id))
        }
        if Self.alibabaBatchModels[provider] != nil { return cache }
        if provider == "moonshotai" || provider == "moonshotai-cn" {
            return usage.cacheWrite > 0 && Self.moonshotBatchNoWrite.contains(normalizedModel)
        }
        if bedrockClaude != nil { return cache || longContext }
        guard let family = vertexClaude else { return false }
        return longContext || (cache && Self.vertexClaudeBatchNoCache.contains(family))
    }

    /// Batch factor for cache reads: `factor`, or 1 where the discounts don't stack. Nil where the docs don't say:
    /// Vertex only says the discounts stack on Gemini 3 and later "for supported models", so the models Google's own
    /// API lists as not stacking get no batch cache price there.
    func batchCacheReadFactor(_ factor: Double) -> Double? {
        // Moonshot's batch page lists $0.10 for a Kimi K2.6 cache hit, not 60% of the standard $0.16 ($0.096):
        // follow the listed price.
        if provider == "moonshotai" && normalizedModel == "kimi-k2.6" { return 0.625 }
        let vertex = isVertexGeminiText
        guard provider == "google" || vertex else { return factor }
        let id = geminiID
        if id == "gemini-2" || id.hasPrefix("gemini-2.") || id.hasPrefix("gemini-2-") { return 1 }
        if Self.geminiBatchFullCache.contains(id) { return vertex ? nil : 1 }
        return factor
    }

    /// A mode or a non-standard service tier was asked for.
    static func asksForTier(mode: String?, serviceTier: String?) -> Bool {
        if let m = mode?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty { return true }
        guard let tier = serviceTier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return false }
        return !tier.isEmpty && !standardTiers.contains(tier)
    }

    /// The cost of `usage`, or nil when the model has no prices.
    ///
    /// Pass `mode` (a name from ``modes``, such as `fast` or `flex`) or the `serviceTier` the provider sent back
    /// (OpenAI's `service_tier`: `priority`, `flex`, `default`) to price the call in that mode. Anthropic turns fast
    /// mode on with `speed`, not a service tier, so pass `mode: "fast"` for it. models.dev lists one price per mode;
    /// past a long-context threshold it goes up by the same factor as the model's own tier price.
    /// A mode with no listed price gives a ``Cost`` with only ``Cost/mode`` set.
    ///
    /// Pass `batch: true` for a call made through the provider's batch API. It is priced with the provider's factor
    /// in ``batchFactors``, at half price for Gemini on Vertex and the Claude models in ``bedrockClaudeBatchModels`` and
    /// ``vertexClaudeBatchModels``, or 20% off for the xAI models in ``xaiBatchModels``. The models in
    /// ``azureOpenAIBatchModels`` and ``alibabaBatchModels`` are halved, and the Kimi models in ``moonshotBatchModels``
    /// get 40% off (a Kimi K2 batch call with cache writes gives no total). A Vertex Gemini batch call with
    /// cache writes gives no total, since Vertex lists no batch cache write price, and so does a Bedrock Claude batch
    /// call with cache tokens. A provider
    /// with no factor, or a batch call that also asks for a mode or a non-standard service tier, gives a ``Cost`` with
    /// ``Cost/batch`` set (plus ``Cost/mode`` when it resolved) and no total.
    ///
    /// Gemini 4 cache writes with no listed price cost 1.25x the input price outside a batch (Google's rule from
    /// Jan 12, 2027).
    ///
    /// Pass `at` (when the call was made) and `region` to apply the model's ``multipliers``, such as DeepSeek's peak
    /// hours or a regional surcharge, on top of mode and batch prices. Without them the cost is the list price, which
    /// for DeepSeek is the off-peak rate. There is no holiday calendar: a DeepSeek call at a weekday peak hour on a
    /// Chinese public holiday is priced at the peak rate unless `isHoliday` returns true for `("CN", at)`.
    /// ``Cost/multiplier`` says by how much a multiplier changed the total.
    public func cost(
        _ usage: TokenBuckets, mode: String? = nil, serviceTier: String? = nil, batch: Bool = false, at: Date? = nil,
        region: String? = nil, isHoliday: (@Sendable (String, Date) -> Bool)? = nil
    ) -> Cost? {
        let factors = matchingFactors(at: at, region: region, isHoliday: isHoliday)
        guard let c = listCost(usage, mode: mode, serviceTier: serviceTier, batch: batch) else { return nil }
        // Azure's batch meters are checked for global, US/EU Data Zone (1.1x) and, on GPT-5.1, APAC Data Zone (1.2x)
        // prices: other regional rates give no total.
        if provider == "azure", c.batch == true, c.totalUSD != nil, let f = factors {
            let rf = (f.input * 1e9).rounded() / 1e9
            let apacOK = rf == 1.2 && Self.azureBatchAPACModels.contains(model.lowercased())
            if !Self.azureBatchRegionFactors.contains(rf) && !apacOK { return Cost(batch: true) }
        }
        return c.applying(factors)
    }

    func listCost(_ usage: TokenBuckets, mode: String?, serviceTier: String?, batch: Bool) -> Cost? {
        let r = resolveMode(mode: mode, serviceTier: serviceTier)
        if batch && (pricing != nil || r?.mode.pricing != nil) {
            if batchFactor == nil || Self.asksForTier(mode: mode, serviceTier: serviceTier) {
                return Cost(mode: r?.name, batch: true)
            }
        }
        let factor = batch ? batchFactor : nil
        // Gemini 4 bills writes at 1.25x the tier's input price, except in a batch (see `paysGeminiWrites`).
        let writeFactor = factor == nil && paysGeminiWrites ? 1.25 : 1
        func batched(_ c: Cost, _ priced: Pricing) -> Cost {
            guard let factor else { return c }
            // Vertex lists no batch cache write price, and doesn't say whether cache reads stack on some models.
            if isVertexGeminiText && usage.cacheWrite > 0 { return Cost(mode: c.mode, batch: true) }
            if claudeBatchGap(usage) { return Cost(mode: c.mode, batch: true) }
            var b = c.scaled(by: factor)
            // With no cache price listed, cache reads cost the input price, so they get the batch cut like input.
            guard let cacheFactor = priced.listsCacheRead(usage) ? batchCacheReadFactor(factor) : factor else {
                if usage.cacheRead > 0 { return Cost(mode: c.mode, batch: true) }
                b.batch = true
                return b
            }
            if cacheFactor != factor, let read = c.cacheReadUSD {
                b.cacheReadUSD = read * cacheFactor
                let parts = [b.inputUSD, b.outputUSD, b.reasoningUSD, b.cacheReadUSD, b.cacheWriteUSD].compactMap { $0 }
                b.totalUSD = parts.isEmpty ? nil : parts.reduce(0, +)
            }
            // Groq: "All batch tokens are billed at the 50% batch rate regardless of cache status."
            if provider == "groq", usage.cacheRead > 0 {
                b.cacheReadUSD = priced.withoutCacheReadPrice.cost(usage).cacheReadUSD.map { $0 * factor }
                let parts = [b.inputUSD, b.outputUSD, b.reasoningUSD, b.cacheReadUSD, b.cacheWriteUSD].compactMap { $0 }
                b.totalUSD = parts.isEmpty ? nil : parts.reduce(0, +)
            }
            b.batch = true
            return b
        }
        guard let r else { return pricing.map { batched($0.cost(usage, writeFactor: writeFactor), $0) } }
        guard let listed = r.mode.pricing else { return Cost(mode: r.name) }
        let priced = Self.modePricing(listed, base: pricing)
        var c = priced.cost(usage, writeFactor: writeFactor)
        c.mode = r.name
        return batched(c, priced)
    }

    /// A mode's prices with the model's long-context tiers carried over, each raised by the same factor as the
    /// model's own tier price, and the model's audio prices scaled the same way when the mode lists none.
    static func modePricing(_ mode: Pricing, base: Pricing?) -> Pricing {
        var p = mode
        p.tiers = []
        guard let base else { return p }
        func scaled(_ rate: Double?, _ over: Double?, _ under: Double?) -> Double? {
            guard let rate, let over, let under, under != 0 else { return nil }
            return rate * over / under
        }
        p.tiers = base.tiers.map { t in
            PriceTier(
                above: t.above, input: scaled(mode.input, t.input, base.input),
                output: scaled(mode.output, t.output, base.output),
                cacheRead: scaled(mode.cacheRead, t.cacheRead, base.cacheRead),
                cacheWrite: scaled(mode.cacheWrite, t.cacheWrite, base.cacheWrite),
                cacheWrite1h: scaled(mode.cacheWrite1h, t.cacheWrite1h, base.cacheWrite1h),
                cacheWrite12h: scaled(mode.cacheWrite12h, t.cacheWrite12h, base.cacheWrite12h),
                reasoning: scaled(mode.reasoning, t.reasoning, base.reasoning),
                inputAudio: scaled(mode.inputAudio, t.inputAudio, base.inputAudio),
                outputAudio: scaled(mode.outputAudio, t.outputAudio, base.outputAudio)
            )
        }
        if p.inputAudio == nil { p.inputAudio = scaled(base.inputAudio, mode.input, base.input) }
        if p.outputAudio == nil { p.outputAudio = scaled(base.outputAudio, mode.output, base.output) }
        return p
    }
}

extension Catalog {
    /// The cost of `usage` on a model, or nil when the model is unknown or has no prices.
    /// `mode`, `serviceTier`, `batch`, `at`, `region` and `isHoliday` work as in
    /// ``ModelInfo/cost(_:mode:serviceTier:batch:at:region:isHoliday:)``.
    ///
    /// With `batch`, an id that names a provider (`azure:gpt-4o`, `bedrock/...`) but was found under another one
    /// (``model(_:)`` falls back to the first-party entry) gives a ``Cost`` with ``Cost/batch`` set and no total, since
    /// the provider it ran on sets its own batch price. A bare Vertex snapshot id (`claude-sonnet-4-6@20260101`)
    /// counts as Vertex.
    public func cost(
        model id: String, usage: TokenBuckets, mode: String? = nil, serviceTier: String? = nil, batch: Bool = false,
        at: Date? = nil, region: String? = nil, isHoliday: (@Sendable (String, Date) -> Bool)? = nil
    ) -> Cost? {
        guard let m = model(id) else { return nil }
        if batch, let asked = requestedProvider(id) ?? Self.vertexSnapshotProvider(id), asked != m.provider,
            !(asked == "google-vertex" && m.provider == "google-vertex-anthropic"),
            m.pricing != nil || !m.modes.isEmpty
        {
            return Cost(mode: m.resolveMode(mode: mode, serviceTier: serviceTier)?.name, batch: true)
        }
        return m.cost(usage, mode: mode, serviceTier: serviceTier, batch: batch, at: at, region: region, isHoliday: isHoliday)
    }

    /// A bare Vertex snapshot id ("claude-sonnet-4-6@20260101") ran on Vertex, which sets its own batch price, even
    /// when ``model(_:)`` finds it under the first-party entry. "...@default" is kept to match token-tariff, though such
    /// ids only resolve on an exact key.
    static func vertexSnapshotProvider(_ id: String) -> String? {
        let s = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let c = Array(s)
        let n = c.count
        if n >= 9, c[n - 9] == "@", c[(n - 8)...].allSatisfy(\.isASCIIDigit) { return "google-vertex" }
        return n > 8 && s.hasSuffix("@default") ? "google-vertex" : nil
    }
}
