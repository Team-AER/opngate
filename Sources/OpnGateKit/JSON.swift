import Foundation

/// Boundary representation for the mixed string, number and choice-map types returned by OPNsense.
public enum JSON: Codable, Sendable, Equatable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral
{
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, new in new }))
    }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let value = try? c.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? c.decode(Double.self) {
            self = .number(value)
        } else if let value = try? c.decode(String.self) {
            self = .string(value)
        } else if let value = try? c.decode([JSON].self) {
            self = .array(value)
        } else {
            self = .object(try c.decode([String: JSON].self))
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
    public var text: String {
        switch self {
        case .bool(let b): b ? "1" : "0"
        case .string(let s): s
        case .number(let d): Int64(exactly: d).map(String.init) ?? String(d)
        default: ""
        }
    }
    public var flag: Bool { ["true", "1", "yes", "on"].contains(text.lowercased()) }
    public var fields: [String: JSON] { if case .object(let o) = self { o } else { [:] } }
    public var list: [JSON] { if case .array(let a) = self { a } else { [] } }
    public var rows: [JSON] { if case .array = self { list } else { self["rows"].list } }
    public subscript(_ key: String) -> JSON {
        get { fields[key] ?? .null }
        set {
            var o = fields
            o[key] = newValue
            self = .object(o)
        }
    }
    public func first(_ keys: String...) -> String {
        keys.lazy.map { self[$0].text }.first { !$0.isEmpty } ?? ""
    }
}

public struct Profile: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var origin: URL
    public var environment: String
    public var allowsChanges: Bool
    public init(id: UUID = UUID(), name: String, origin: URL, environment: String, allowsChanges: Bool = false) {
        self.id = id
        self.name = name
        self.origin = origin
        self.environment = environment
        self.allowsChanges = allowsChanges
    }
    public static let disconnected = Profile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
        name: "Disconnected", origin: URL(string: "https://disconnected.invalid")!, environment: "Read only")
}

public protocol Transport: Sendable {
    /// Relative API path, GET for nil and JSON POST for a body. No automatic replay.
    func request(_ path: String, body: JSON?) async throws -> JSON
    func invalidate() async
}
