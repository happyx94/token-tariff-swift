import Foundation

/// Dollar amounts a gateway returned with its usage data.
///
/// Compare this report with the catalog estimate in ``Cost/totalUSD``.
/// The amounts describe different views of the request and can overlap.
public struct ReportedCost: Sendable, Equatable {
    /// The gateway's reported cost in USD. A reported zero is preserved.
    public let totalUSD: Double?
    /// The market price of the request in USD, when reported.
    public let marketUSD: Double?
    /// The upstream provider's reported inference cost in USD.
    public let upstreamUSD: Double?
    /// Whether the request used the caller's provider key, if specified.
    public let byok: Bool?

    /// Reads a usage object. Returns nil if it has no valid amount, even if it has a BYOK flag.
    public init?(usage: RawJSON) {
        // Some SDKs wrap the provider's usage once in raw.
        let u: RawJSON
        if usage["cost"] == nil, let raw = usage["raw"], case .object = raw {
            u = raw
        } else {
            u = usage
        }
        totalUSD = Self.usd(u["cost"])
        marketUSD = Self.usd(u["market_cost"]) ?? Self.usd(u["marketCost"])
        upstreamUSD = Self.usd(u["cost_details"]?["upstream_inference_cost"])
            ?? Self.usd(u["costDetails"]?["upstreamInferenceCost"])
        guard totalUSD != nil || marketUSD != nil || upstreamUSD != nil else { return nil }

        if case .bool(let flag) = u["is_byok"] {
            byok = flag
        } else if case .bool(let flag) = u["isByok"] {
            byok = flag
        } else {
            byok = nil
        }
    }

    /// Decodes the usage object from JSON. Throws for malformed JSON.
    public init?(usageJSON data: Data) throws {
        self.init(usage: try RawJSON(data: data))
    }

    private static func usd(_ value: RawJSON?) -> Double? {
        if let n = value?.number { return n.isFinite && n >= 0 ? n : nil }
        guard let text = value?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.range(of: #"^[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil,
              let n = Double(text), n.isFinite else { return nil }
        return n
    }
}
