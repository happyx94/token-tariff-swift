/// One long-context price band. Prices are USD per 1M tokens.
public struct PriceTier: Sendable, Equatable, Codable {
    /// The tier applies when prompt tokens (input + cache read + cache write) are above this.
    public var above: Int
    public var input: Double?
    public var output: Double?
    public var cacheRead: Double?
    public var cacheWrite: Double?
    public var cacheWrite1h: Double?
    public var cacheWrite12h: Double?
    public var reasoning: Double?
    public var inputAudio: Double?
    public var outputAudio: Double?

    public init(
        above: Int, input: Double? = nil, output: Double? = nil, cacheRead: Double? = nil,
        cacheWrite: Double? = nil, cacheWrite1h: Double? = nil, cacheWrite12h: Double? = nil,
        reasoning: Double? = nil, inputAudio: Double? = nil, outputAudio: Double? = nil
    ) {
        self.above = above
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.cacheWrite1h = cacheWrite1h
        self.cacheWrite12h = cacheWrite12h
        self.reasoning = reasoning
        self.inputAudio = inputAudio
        self.outputAudio = outputAudio
    }
}

/// A model's prices. All prices are USD per 1M tokens.
public struct Pricing: Sendable, Equatable, Codable {
    public var input: Double?
    public var output: Double?
    public var cacheRead: Double?
    /// Cache writes with the default lifetime (Anthropic 5m, OpenAI 30m).
    public var cacheWrite: Double?
    /// Anthropic 1h cache writes. Defaults to 2x `input`.
    public var cacheWrite1h: Double?
    /// OpenAI 12h cache writes. Defaults to 2.5x `input` when `cacheWrite` is listed, else `input`.
    public var cacheWrite12h: Double?
    /// Only set when the provider lists a separate reasoning price. Reasoning uses `output` otherwise.
    public var reasoning: Double?
    /// Uncached audio input. Audio input uses `input` when this is nil.
    public var inputAudio: Double?
    /// Audio output. Audio output uses `output` when this is nil.
    public var outputAudio: Double?
    /// Long-context bands, sorted by `above`.
    public internal(set) var tiers: [PriceTier]
    /// Price multipliers for the time and region of a call, such as DeepSeek's peak hours. Empty when the catalog
    /// lists none (models.dev's v1 API leaves them out). See ``PriceMultiplier``.
    public var multipliers: [PriceMultiplier]

    public init(
        input: Double? = nil, output: Double? = nil, cacheRead: Double? = nil, cacheWrite: Double? = nil,
        cacheWrite1h: Double? = nil, cacheWrite12h: Double? = nil, reasoning: Double? = nil,
        inputAudio: Double? = nil, outputAudio: Double? = nil, tiers: [PriceTier] = [],
        multipliers: [PriceMultiplier] = []
    ) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.cacheWrite1h = cacheWrite1h
        self.cacheWrite12h = cacheWrite12h
        self.reasoning = reasoning
        self.inputAudio = inputAudio
        self.outputAudio = outputAudio
        self.tiers = tiers.sorted { $0.above < $1.above }
        self.multipliers = multipliers
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            input: try c.decodeIfPresent(Double.self, forKey: .input),
            output: try c.decodeIfPresent(Double.self, forKey: .output),
            cacheRead: try c.decodeIfPresent(Double.self, forKey: .cacheRead),
            cacheWrite: try c.decodeIfPresent(Double.self, forKey: .cacheWrite),
            cacheWrite1h: try c.decodeIfPresent(Double.self, forKey: .cacheWrite1h),
            cacheWrite12h: try c.decodeIfPresent(Double.self, forKey: .cacheWrite12h),
            reasoning: try c.decodeIfPresent(Double.self, forKey: .reasoning),
            inputAudio: try c.decodeIfPresent(Double.self, forKey: .inputAudio),
            outputAudio: try c.decodeIfPresent(Double.self, forKey: .outputAudio),
            tiers: try c.decodeIfPresent([PriceTier].self, forKey: .tiers) ?? [],
            multipliers: try c.decodeIfPresent([PriceMultiplier].self, forKey: .multipliers) ?? []
        )
    }
}

/// Token limits of a model.
public struct ModelLimits: Sendable, Equatable, Codable {
    /// Total context window (input + output).
    public internal(set) var context: Int?
    /// Max input tokens, when the provider lists one separately.
    public internal(set) var input: Int?
    /// Max output tokens.
    public internal(set) var output: Int?

    /// Negative limits are dropped (nil).
    public init(context: Int? = nil, input: Int? = nil, output: Int? = nil) {
        func ok(_ n: Int?) -> Int? { n.flatMap { $0 >= 0 ? $0 : nil } }
        self.context = ok(context)
        self.input = ok(input)
        self.output = ok(output)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            context: try c.decodeIfPresent(Int.self, forKey: .context),
            input: try c.decodeIfPresent(Int.self, forKey: .input),
            output: try c.decodeIfPresent(Int.self, forKey: .output)
        )
    }
}

/// A speed or service mode a model can run in, such as OpenAI priority and flex or Anthropic's fast mode.
public struct ModelMode: Sendable, Equatable, Codable {
    /// The `service_tier` value that turns the mode on, lowercased, when the provider uses one.
    public var serviceTier: String?
    /// The mode's prices. Nil when models.dev lists the mode with no price, in which case a cost in this mode
    /// can't be worked out. `tiers` is always empty: the model's own long-context tiers are scaled to the mode
    /// when a cost is worked out.
    public var pricing: Pricing?

    public init(serviceTier: String? = nil, pricing: Pricing? = nil) {
        self.serviceTier = serviceTier?.lowercased()
        if var p = pricing {
            p.tiers = []
            self.pricing = p
        } else {
            self.pricing = nil
        }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            serviceTier: try c.decodeIfPresent(String.self, forKey: .serviceTier),
            pricing: try c.decodeIfPresent(Pricing.self, forKey: .pricing)
        )
    }
}

/// A model in a ``Catalog``.
public struct ModelInfo: Sendable, Equatable, Codable {
    /// Canonical id, `provider:model`, lowercased.
    public var id: String { "\(provider):\(model)" }
    public internal(set) var provider: String
    public internal(set) var model: String
    public var name: String?
    public var limits: ModelLimits
    /// Nil when the catalog lists no prices for the model.
    public var pricing: Pricing?
    /// Modes by lowercased name, such as `fast` or `flex`. Empty when the model has none.
    public var modes: [String: ModelMode]
    /// For example `deprecated`, `beta` or `alpha`.
    public var status: String?

    public init(
        provider: String, model: String, name: String? = nil, limits: ModelLimits = ModelLimits(),
        pricing: Pricing? = nil, modes: [String: ModelMode] = [:], status: String? = nil
    ) {
        self.provider = provider.lowercased()
        self.model = model.lowercased()
        self.name = name
        self.limits = limits
        self.pricing = pricing
        var lowered: [String: ModelMode] = [:]
        for (k, v) in modes { lowered[k.lowercased()] = v }
        self.modes = lowered
        self.status = status
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            provider: try c.decode(String.self, forKey: .provider),
            model: try c.decode(String.self, forKey: .model),
            name: try c.decodeIfPresent(String.self, forKey: .name),
            limits: try c.decodeIfPresent(ModelLimits.self, forKey: .limits) ?? ModelLimits(),
            pricing: try c.decodeIfPresent(Pricing.self, forKey: .pricing),
            modes: try c.decodeIfPresent([String: ModelMode].self, forKey: .modes) ?? [:],
            status: try c.decodeIfPresent(String.self, forKey: .status)
        )
    }
}
