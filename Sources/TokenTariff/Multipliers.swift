import Foundation

/// A price multiplier from models.dev (`cost.multipliers` in its v2 API): the model's prices times `factor` when the
/// call matches `when`.
///
/// Only conditions on the time and region of a call are read (`utc_days`, `utc_hours`, `date`, `holiday`, `region`,
/// combined with `all`, `any` and `not`). Rules with other conditions, such as batch or service tier, are dropped
/// when a catalog is decoded, since `batch` and the model's modes price those already.
///
/// `factor` is a number, or per-modality and per-price factors such as `{"text": {"input": {"price": 1.5}}}`.
public struct PriceMultiplier: Sendable, Equatable, Codable {
    /// The condition, as models.dev writes it.
    public var when: RawJSON
    /// The factor, as models.dev writes it.
    public var factor: RawJSON

    public init(when: RawJSON, factor: RawJSON) {
        self.when = when
        self.factor = factor
    }

    /// DeepSeek's peak hours, from its Models & Pricing page: off-peak rates are half the peak rates, and peak is
    /// 01:00 to 04:00 and 06:00 to 10:00 UTC, Monday through Friday, except Chinese public holidays. models.dev lists
    /// the off-peak rates plus this rule. Used for DeepSeek models that have no multipliers, as in a catalog decoded
    /// from models.dev's v1 API, which leaves them out.
    public static let deepseekPeak = PriceMultiplier(
        when: .object([
            "utc_days": .object(["in": .array(["mon", "tue", "wed", "thu", "fri"].map { .string($0) })]),
            "any": .array([
                .object(["all": .array([
                    .object(["utc_hours": .object(["gte": .string("01:00")])]),
                    .object(["utc_hours": .object(["lt": .string("04:00")])]),
                ])]),
                .object(["all": .array([
                    .object(["utc_hours": .object(["gte": .string("06:00")])]),
                    .object(["utc_hours": .object(["lt": .string("10:00")])]),
                ])]),
            ]),
            "not": .object(["holiday": .object(["equals": .string("CN")])]),
        ]),
        factor: .number(2)
    )

    static let maxRules = 16
    static let maxDepth = 6
    static let maxFactor = 10.0
    static let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    static let ops: [String: Set<String>] = [
        "utc_days": ["equals", "in"],
        "utc_hours": ["equals", "lt", "lte", "gt", "gte"],
        "date": ["equals", "lt", "lte", "gt", "gte"],
        "holiday": ["equals", "in"],
        "region": ["equals", "in"],
    ]

    /// The multipliers token-tariff can apply from a models.dev list. Rules with other conditions or factors it
    /// can't read are dropped, and so is a list of more than 16.
    static func parse(_ raw: RawJSON?) -> [PriceMultiplier] {
        guard let list = raw?.array else { return [] }
        var out: [PriceMultiplier] = []
        for r in list {
            guard let when = r["when"], let factor = r["factor"], validWhen(when, 0), validFactor(factor) else { continue }
            out.append(PriceMultiplier(when: when, factor: factor))
        }
        return out.count <= maxRules ? out : []
    }

    static func okFactor(_ v: RawJSON?) -> Double? {
        guard let n = v?.number, n.isFinite, n >= 0, n <= maxFactor else { return nil }
        return n
    }

    /// "HH:MM" to minutes since midnight.
    static func minutes(_ v: RawJSON?) -> Int? {
        guard let s = v?.string else { return nil }
        let c = Array(s)
        guard c.count == 5, c[2] == ":", let h = Int(String(c[0..<2])), let m = Int(String(c[3..<5])),
            c[0].isASCIIDigit, c[1].isASCIIDigit, c[3].isASCIIDigit, c[4].isASCIIDigit, h <= 24, m <= 59
        else { return nil }
        return h * 60 + m
    }

    static func isDate(_ v: RawJSON?) -> String? {
        guard let s = v?.string else { return nil }
        let c = Array(s)
        guard c.count == 10, c[4] == "-", c[7] == "-",
            c.enumerated().allSatisfy({ $0.offset == 4 || $0.offset == 7 || $0.element.isASCIIDigit })
        else { return nil }
        return s
    }

    static func validWhen(_ w: RawJSON, _ depth: Int) -> Bool {
        guard let o = w.object, depth <= maxDepth, !o.isEmpty else { return false }
        return o.allSatisfy { k, v in
            if k == "all" || k == "any" {
                guard let a = v.array, !a.isEmpty else { return false }
                return a.allSatisfy { validWhen($0, depth + 1) }
            }
            if k == "not" { return validWhen(v, depth + 1) }
            guard let allowed = ops[k], let vo = v.object, !vo.isEmpty else { return false }
            return vo.allSatisfy { op, x in
                guard allowed.contains(op) else { return false }
                func one(_ y: RawJSON) -> Bool {
                    switch k {
                    case "utc_days": return y.string.map { days.contains($0) } ?? false
                    case "utc_hours": return minutes(y) != nil
                    case "date": return isDate(y) != nil
                    default: return !(y.string ?? "").isEmpty
                    }
                }
                if op == "in" {
                    guard let a = x.array, !a.isEmpty else { return false }
                    return a.allSatisfy(one)
                }
                return one(x)
            }
        }
    }

    static func validSide(_ s: RawJSON, _ keys: [String: (RawJSON) -> Bool]) -> Bool {
        if okFactor(s) != nil { return true }
        guard let o = s.object else { return false }
        return o.allSatisfy { k, v in keys[k].map { $0(v) } ?? false }
    }

    static func validFactor(_ f: RawJSON) -> Bool {
        if okFactor(f) != nil { return true }
        guard let o = f.object else { return false }
        let cache: (RawJSON) -> Bool = { validSide($0, ["read": { okFactor($0) != nil }, "write": { okFactor($0) != nil }]) }
        let input: (RawJSON) -> Bool = { validSide($0, ["price": { okFactor($0) != nil }, "cache": cache]) }
        let output: (RawJSON) -> Bool = { validSide($0, ["price": { okFactor($0) != nil }, "reasoning": { okFactor($0) != nil }]) }
        let known = o.filter { $0.key == "text" || $0.key == "audio" }
        return !known.isEmpty && known.allSatisfy { validSide($0.value, ["input": input, "output": output]) }
    }
}

/// Per-price factors, 1 where a multiplier leaves the price alone.
struct PriceFactors: Equatable {
    var input = 1.0, cacheRead = 1.0, cacheWrite = 1.0, output = 1.0, reasoning = 1.0, inputAudio = 1.0, outputAudio = 1.0

    init() {}

    init(_ f: RawJSON) {
        if let k = PriceMultiplier.okFactor(f) {
            (input, cacheRead, cacheWrite, output, reasoning, inputAudio, outputAudio) = (k, k, k, k, k, k, k)
            return
        }
        func side(_ v: RawJSON?, _ key: String) -> RawJSON? { PriceMultiplier.okFactor(v) != nil ? v : v?[key] }
        func inSide(_ s: RawJSON?) -> (price: Double, read: Double, write: Double) {
            if let k = PriceMultiplier.okFactor(s) { return (k, k, k) }
            return (
                PriceMultiplier.okFactor(s?["price"]) ?? 1, PriceMultiplier.okFactor(s?["cache"]?["read"]) ?? 1,
                PriceMultiplier.okFactor(s?["cache"]?["write"]) ?? 1
            )
        }
        func outSide(_ s: RawJSON?) -> (price: Double, reasoning: Double) {
            if let k = PriceMultiplier.okFactor(s) { return (k, k) }
            let price = PriceMultiplier.okFactor(s?["price"]) ?? 1
            return (price, PriceMultiplier.okFactor(s?["reasoning"]) ?? price)
        }
        if let text = f["text"] {
            let i = inSide(side(text, "input"))
            let o = outSide(side(text, "output"))
            (input, cacheRead, cacheWrite, output, reasoning) = (i.price, i.read, i.write, o.price, o.reasoning)
        }
        if let audio = f["audio"] {
            inputAudio = inSide(side(audio, "input")).price
            outputAudio = outSide(side(audio, "output")).price
        }
    }

    mutating func multiply(_ o: PriceFactors) {
        input *= o.input
        cacheRead *= o.cacheRead
        cacheWrite *= o.cacheWrite
        output *= o.output
        reasoning *= o.reasoning
        inputAudio *= o.inputAudio
        outputAudio *= o.outputAudio
    }
}

/// The time, region and holiday hook of a call. A condition that needs a value the call doesn't give is unknown, and
/// an unknown condition never applies a multiplier.
struct CallContext {
    var at: Date?
    var region: String?
    var isHoliday: (@Sendable (String, Date) -> Bool)?

    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private static func and(_ xs: [Bool?]) -> Bool? {
        if xs.contains(false) { return false }
        return xs.contains(where: { $0 == nil }) ? nil : true
    }

    private static func or(_ xs: [Bool?]) -> Bool? {
        if xs.contains(true) { return true }
        return xs.contains(where: { $0 == nil }) ? nil : false
    }

    private static func compare<T: Comparable>(_ value: T, _ ops: [String: RawJSON], _ read: (RawJSON) -> T?) -> Bool? {
        var out: [Bool?] = []
        for (op, raw) in ops {
            if op == "in" {
                guard let a = raw.array else { return nil }
                out.append(a.contains { read($0) == value })
                continue
            }
            guard let x = read(raw) else { return nil }
            switch op {
            case "equals": out.append(value == x)
            case "lt": out.append(value < x)
            case "lte": out.append(value <= x)
            case "gt": out.append(value > x)
            case "gte": out.append(value >= x)
            default: return nil
            }
        }
        return and(out)
    }

    /// true, false, or nil when the call doesn't say.
    func evaluate(_ when: RawJSON, depth: Int = 0) -> Bool? {
        guard let o = when.object, depth <= PriceMultiplier.maxDepth, !o.isEmpty else { return nil }
        var out: [Bool?] = []
        for (k, v) in o {
            switch k {
            case "all", "any":
                guard let a = v.array, !a.isEmpty else { return nil }
                let xs = a.map { evaluate($0, depth: depth + 1) }
                out.append(k == "all" ? Self.and(xs) : Self.or(xs))
                continue
            case "not":
                out.append(evaluate(v, depth: depth + 1).map { !$0 })
                continue
            default: break
            }
            guard let ops = v.object else { return nil }
            let lower: (RawJSON) -> String? = { $0.string?.lowercased() }
            switch k {
            case "utc_days":
                guard let at else { out.append(nil); continue }
                let day = PriceMultiplier.days[Self.utc.component(.weekday, from: at) - 1]
                out.append(Self.compare(day, ops, lower))
            case "utc_hours":
                guard let at else { out.append(nil); continue }
                let c = Self.utc.dateComponents([.hour, .minute], from: at)
                out.append(Self.compare((c.hour ?? 0) * 60 + (c.minute ?? 0), ops) { PriceMultiplier.minutes($0) })
            case "date":
                guard let at else { out.append(nil); continue }
                let c = Self.utc.dateComponents([.year, .month, .day], from: at)
                let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
                out.append(Self.compare(day, ops) { PriceMultiplier.isDate($0) })
            case "region":
                guard let region else { out.append(nil); continue }
                out.append(Self.compare(region, ops, lower))
            case "holiday":
                guard let at else { out.append(nil); continue }
                guard ops.keys.allSatisfy({ $0 == "equals" || $0 == "in" }) else { return nil }
                let codes: [RawJSON]
                if let list = ops["in"] {
                    guard let a = list.array else { return nil }
                    codes = a
                } else {
                    codes = ops["equals"].map { [$0] } ?? []
                }
                let check = isHoliday
                out.append(codes.contains { c in c.string.map { check?($0.uppercased(), at) == true } ?? false })
            default: return nil
            }
        }
        return Self.and(out)
    }
}

extension ModelInfo {
    /// The multipliers for this model: its own, else ``PriceMultiplier/deepseekPeak`` for a DeepSeek model.
    public var multipliers: [PriceMultiplier] {
        if let own = pricing?.multipliers, !own.isEmpty { return own }
        return provider == "deepseek" ? [.deepseekPeak] : []
    }

    /// The combined factors of every multiplier that matches the call, or nil when none does.
    func matchingFactors(at: Date?, region: String?, isHoliday: (@Sendable (String, Date) -> Bool)?) -> PriceFactors? {
        let region = region?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ctx = CallContext(at: at, region: region?.isEmpty == false ? region : nil, isHoliday: isHoliday)
        if ctx.at == nil && ctx.region == nil { return nil }
        let rules = multipliers
        var out: PriceFactors?
        for r in rules where ctx.evaluate(r.when) == true {
            if out == nil { out = PriceFactors() }
            out?.multiply(PriceFactors(r.factor))
        }
        return out
    }
}

extension Cost {
    /// This cost with `f` applied, and ``multiplier`` set when it changed the total.
    func applying(_ f: PriceFactors?) -> Cost {
        guard let f, let before = totalUSD else { return self }
        var c = self
        let audioIn = inputUSD != nil ? (inputAudioUSD ?? 0) : 0
        let audioOut = outputUSD != nil ? (outputAudioUSD ?? 0) : 0
        c.inputUSD = inputUSD.map { ($0 - audioIn) * f.input + audioIn * f.inputAudio }
        c.outputUSD = outputUSD.map { ($0 - audioOut) * f.output + audioOut * f.outputAudio }
        c.reasoningUSD = reasoningUSD.map { $0 * f.reasoning }
        c.cacheReadUSD = cacheReadUSD.map { $0 * f.cacheRead }
        c.cacheWriteUSD = cacheWriteUSD.map { $0 * f.cacheWrite }
        c.inputAudioUSD = inputAudioUSD.map { $0 * f.inputAudio }
        c.outputAudioUSD = outputAudioUSD.map { $0 * f.outputAudio }
        let parts = [c.inputUSD, c.outputUSD, c.reasoningUSD, c.cacheReadUSD, c.cacheWriteUSD].compactMap { $0 }
        c.totalUSD = parts.isEmpty ? nil : parts.reduce(0, +)
        if let after = c.totalUSD, before != 0, after != before {
            // Rounded so 1.1x reads 1.1, not 1.0999999999999999.
            let k = (after / before * 1e9).rounded() / 1e9
            if k != 1 { c.multiplier = k }
        }
        return c
    }
}
