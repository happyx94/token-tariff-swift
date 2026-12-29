import Foundation

/// A decoded JSON value. Usage objects come in many shapes, so they are read as plain JSON.
public enum RawJSON: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([RawJSON])
    case object([String: RawJSON])

    /// Decodes JSON text.
    public init(data: Data) throws {
        self = try JSONDecoder().decode(RawJSON.self, from: data)
    }

    /// Converts any `Encodable` value, such as a usage struct from another SDK, by encoding it to JSON first.
    public init(encoding value: some Encodable) throws {
        try self.init(data: JSONEncoder().encode(value))
    }

    /// The member for `key` when this is an object.
    public subscript(key: String) -> RawJSON? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    /// The value when this is a number.
    public var number: Double? {
        if case .number(let n) = self { return n }
        return nil
    }

    /// The value when this is a string.
    public var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    /// The elements when this is an array.
    public var array: [RawJSON]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// The members when this is an object.
    public var object: [String: RawJSON]? {
        if case .object(let o) = self { return o }
        return nil
    }

    /// True when this is an object that has any of `keys`.
    func has(_ keys: String...) -> Bool {
        guard let o = object else { return false }
        return keys.contains { o[$0] != nil }
    }

    /// A finite, non-negative number at `key`.
    func count(_ key: String) -> Double? {
        guard let n = self[key]?.number, n.isFinite, n >= 0 else { return nil }
        return n
    }
}

extension RawJSON: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let n = try? c.decode(Double.self) {
            // Numbers first: token counts matter here, booleans don't.
            self = .number(n)
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([RawJSON].self) {
            self = .array(a)
        } else if let o = try? c.decode([String: RawJSON].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}
