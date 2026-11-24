import Foundation

/// Unsigned LEB128 varints, 1 to 10 bytes, minimal form only.
enum Varint {
    static func encode(_ value: UInt64, into out: inout [UInt8]) {
        var v = value
        while v >= 0x80 {
            out.append(UInt8(truncatingIfNeeded: v) | 0x80)
            v >>= 7
        }
        out.append(UInt8(v))
    }

    static func encode(_ value: UInt64) -> [UInt8] {
        var out: [UInt8] = []
        encode(value, into: &out)
        return out
    }

    /// Reads one varint at `index` and advances it.
    /// - Throws: `CodecError.truncated` when input ends inside the varint;
    ///   `CodecError.invalidVarint` for more than 10 bytes, overflow, or a non-minimal form.
    static func decode(_ bytes: [UInt8], at index: inout Int) throws -> UInt64 {
        var result: UInt64 = 0
        var count = 0
        while true {
            guard index < bytes.count else { throw CodecError.truncated }
            let byte = bytes[index]
            index += 1
            count += 1
            if count == 10 && byte > 0x01 { throw CodecError.invalidVarint }
            result |= UInt64(byte & 0x7F) << UInt64(7 * (count - 1))
            if byte & 0x80 == 0 {
                if count > 1 && byte == 0 { throw CodecError.invalidVarint }
                return result
            }
        }
    }
}

/// Writes a TLV body. Callers write fields in ascending tag order.
struct TLVWriter {
    private(set) var bytes: [UInt8] = []

    mutating func field(_ tag: UInt8, _ value: [UInt8]) {
        bytes.append(tag)
        Varint.encode(UInt64(value.count), into: &bytes)
        bytes.append(contentsOf: value)
    }

    mutating func int32(_ tag: UInt8, _ value: Int32) {
        field(tag, Varint.encode(UInt64(bitPattern: Int64(value))))
    }

    mutating func int32(_ tag: UInt8, _ value: Int32?) {
        if let value { int32(tag, value) }
    }

    mutating func int64(_ tag: UInt8, _ value: Int64) {
        field(tag, Varint.encode(UInt64(bitPattern: value)))
    }

    mutating func bool(_ tag: UInt8, _ value: Bool) {
        field(tag, [value ? 1 : 0])
    }

    mutating func string(_ tag: UInt8, _ value: String) {
        field(tag, Array(value.utf8))
    }

    mutating func string(_ tag: UInt8, _ value: String?) {
        if let value { string(tag, value) }
    }

    mutating func bytes(_ tag: UInt8, _ value: Data?) {
        if let value { field(tag, Array(value)) }
    }

    mutating func enumValue<E: WireEnum>(_ tag: UInt8, _ value: E) {
        int32(tag, value.rawValue)
    }

    mutating func enumValue<E: WireEnum>(_ tag: UInt8, _ value: E?) {
        if let value { int32(tag, value.rawValue) }
    }

    mutating func message<M: TLVBody>(_ tag: UInt8, _ value: M) {
        var nested = TLVWriter()
        value.write(to: &nested)
        field(tag, nested.bytes)
    }

    mutating func message<M: TLVBody>(_ tag: UInt8, _ value: M?) {
        if let value { message(tag, value) }
    }

    mutating func repeated<M: TLVBody>(_ tag: UInt8, _ values: [M]) {
        for value in values { message(tag, value) }
    }
}

/// Parses a TLV body up front, then hands out typed field values.
/// Tags the caller never asks for are skipped.
struct TLVReader {
    private var fields: [UInt8: [[UInt8]]] = [:]

    init(_ body: [UInt8]) throws {
        var index = 0
        while index < body.count {
            let tag = body[index]
            index += 1
            let length = try Varint.decode(body, at: &index)
            guard length <= UInt64(body.count - index) else { throw CodecError.truncated }
            let end = index + Int(length)
            fields[tag, default: []].append(Array(body[index..<end]))
            index = end
        }
    }

    private func single(_ tag: UInt8) throws -> [UInt8]? {
        guard let values = fields[tag] else { return nil }
        guard values.count == 1 else { throw CodecError.duplicateField(tag: tag) }
        return values[0]
    }

    private func required(_ tag: UInt8) throws -> [UInt8] {
        guard let value = try single(tag) else { throw CodecError.missingField(tag: tag) }
        return value
    }

    // MARK: Value decoders

    /// The whole value must be exactly one varint.
    private static func varintValue(_ value: [UInt8]) throws -> UInt64 {
        guard !value.isEmpty else { throw CodecError.invalidVarint }
        var index = 0
        let v = try Varint.decode(value, at: &index)
        guard index == value.count else { throw CodecError.invalidVarint }
        return v
    }

    private static func decodeInt32(_ value: [UInt8], tag: UInt8) throws -> Int32 {
        let wide = Int64(bitPattern: try varintValue(value))
        guard let narrow = Int32(exactly: wide) else { throw CodecError.valueOutOfRange(tag: tag) }
        return narrow
    }

    private static func decodeInt64(_ value: [UInt8]) throws -> Int64 {
        Int64(bitPattern: try varintValue(value))
    }

    private static func decodeBool(_ value: [UInt8], tag: UInt8) throws -> Bool {
        if value == [0] { return false }
        if value == [1] { return true }
        throw CodecError.invalidBool(tag: tag)
    }

    private static func decodeString(_ value: [UInt8], tag: UInt8) throws -> String {
        guard let string = Bytes.string(fromUTF8: value) else { throw CodecError.invalidUtf8(tag: tag) }
        return string
    }

    private static func decodeEnum<E: WireEnum>(_ value: [UInt8], tag: UInt8) throws -> E {
        let raw = try decodeInt32(value, tag: tag)
        if let known = E(rawValue: raw) { return known }
        if let fallback = E.unknownFallback { return fallback }
        throw CodecError.invalidEnumValue(tag: tag, value: Int64(raw))
    }

    // MARK: Accessors

    func int32(_ tag: UInt8) throws -> Int32 { try Self.decodeInt32(required(tag), tag: tag) }
    func optionalInt32(_ tag: UInt8) throws -> Int32? { try single(tag).map { try Self.decodeInt32($0, tag: tag) } }
    func int64(_ tag: UInt8) throws -> Int64 { try Self.decodeInt64(required(tag)) }
    func bool(_ tag: UInt8) throws -> Bool { try Self.decodeBool(required(tag), tag: tag) }
    func string(_ tag: UInt8) throws -> String { try Self.decodeString(required(tag), tag: tag) }
    func optionalString(_ tag: UInt8) throws -> String? { try single(tag).map { try Self.decodeString($0, tag: tag) } }
    func optionalBytes(_ tag: UInt8) throws -> Data? { try single(tag).map { Data($0) } }
    func enumValue<E: WireEnum>(_ tag: UInt8) throws -> E { try Self.decodeEnum(required(tag), tag: tag) }
    func optionalEnum<E: WireEnum>(_ tag: UInt8) throws -> E? { try single(tag).map { try Self.decodeEnum($0, tag: tag) } }
    func message<M: TLVBody>(_ tag: UInt8) throws -> M { try M(reader: TLVReader(required(tag))) }
    func optionalMessage<M: TLVBody>(_ tag: UInt8) throws -> M? { try single(tag).map { try M(reader: TLVReader($0)) } }
    func repeated<M: TLVBody>(_ tag: UInt8) throws -> [M] {
        try (fields[tag] ?? []).map { try M(reader: TLVReader($0)) }
    }
}

/// A struct encoded as a TLV body (a message payload or a nested message).
protocol TLVBody {
    func write(to writer: inout TLVWriter)
    init(reader: TLVReader) throws
}

/// An enum encoded as `int32`. Enums whose value 0 is `unknown` set `unknownFallback`.
protocol WireEnum: RawRepresentable where RawValue == Int32 {
    static var unknownFallback: Self? { get }
}
