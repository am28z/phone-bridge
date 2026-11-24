import Foundation
import XCTest
@testable import BridgeProtocol

struct VectorError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// A thin wrapper over `JSONSerialization` output.
struct J {
    let value: Any?
    let path: String

    init(_ value: Any?, path: String = "$") {
        self.value = value
        self.path = path
    }

    subscript(key: String) -> J {
        J((value as? [String: Any])?[key], path: "\(path).\(key)")
    }

    func has(_ key: String) -> Bool {
        guard let dict = value as? [String: Any], let v = dict[key] else { return false }
        return !(v is NSNull)
    }

    var isNull: Bool { value == nil || value is NSNull }

    func array() throws -> [J] {
        guard let list = value as? [Any] else { throw VectorError("\(path): expected array") }
        return list.enumerated().map { J($0.element, path: "\(path)[\($0.offset)]") }
    }

    func string() throws -> String {
        guard let s = value as? String else { throw VectorError("\(path): expected string") }
        return s
    }

    func optionalString() throws -> String? { isNull ? nil : try string() }

    func data() throws -> Data {
        try Hex.decode(string(), path: path)
    }

    func optionalData() throws -> Data? { isNull ? nil : try data() }

    func bool() throws -> Bool {
        guard let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
            throw VectorError("\(path): expected bool")
        }
        return n.boolValue
    }

    /// A JSON integer or a decimal string.
    func int64() throws -> Int64 {
        if let s = value as? String {
            guard let v = Int64(s) else { throw VectorError("\(path): bad int64 string \(s)") }
            return v
        }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), !CFNumberIsFloatType(n) else {
            throw VectorError("\(path): expected integer")
        }
        return n.int64Value
    }

    func int32() throws -> Int32 {
        let wide = try int64()
        guard let v = Int32(exactly: wide) else { throw VectorError("\(path): out of int32 range") }
        return v
    }

    func optionalInt32() throws -> Int32? { isNull ? nil : try int32() }

    func int() throws -> Int { Int(try int64()) }

    /// A decimal string holding an unsigned 64-bit value.
    func uint64() throws -> UInt64 {
        if let s = value as? String {
            guard let v = UInt64(s) else { throw VectorError("\(path): bad u64 string \(s)") }
            return v
        }
        let v = try int64()
        guard v >= 0 else { throw VectorError("\(path): negative u64") }
        return UInt64(v)
    }
}

enum Hex {
    static func decode(_ s: String, path: String = "") throws -> Data {
        let chars = Array(s.utf8)
        guard chars.count % 2 == 0 else { throw VectorError("\(path): odd hex length") }
        var out = [UInt8]()
        out.reserveCapacity(chars.count / 2)
        func nibble(_ c: UInt8) throws -> UInt8 {
            switch c {
            case 48...57: return c - 48
            case 97...102: return c - 87
            case 65...70: return c - 55
            default: throw VectorError("\(path): bad hex char")
            }
        }
        var i = 0
        while i < chars.count {
            out.append(try nibble(chars[i]) << 4 | nibble(chars[i + 1]))
            i += 2
        }
        return Data(out)
    }

    static func encode(_ d: Data) -> String {
        d.map { String(format: "%02x", $0) }.joined()
    }
}

enum Vectors {
    static let url: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // BridgeProtocolTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // swift
        .deletingLastPathComponent() // protocol
        .appendingPathComponent("vectors")
        .appendingPathComponent("vectors.json")

    static func load() throws -> J {
        let data = try Data(contentsOf: url)
        return J(try JSONSerialization.jsonObject(with: data))
    }
}

func errorCode(_ error: Error) -> String {
    (error as? BridgeProtocolError)?.code ?? "non-protocol error: \(error)"
}

/// Asserts that `body` throws a `BridgeProtocolError` with `code`.
func assertThrowsCode<T>(
    _ code: String,
    _ context: String,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ body: () throws -> T
) {
    do {
        _ = try body()
        XCTFail("\(context): expected error \(code), got success", file: file, line: line)
    } catch {
        XCTAssertEqual(errorCode(error), code, "\(context)", file: file, line: line)
    }
}

// MARK: - JSON to Message

enum MessageMapper {
    static func enumCase<E: CaseIterable>(_ type: E.Type, _ j: J) throws -> E {
        let name = try j.string()
        guard let match = E.allCases.first(where: { String(describing: $0) == name }) else {
            throw VectorError("\(j.path): unknown \(E.self) case \(name)")
        }
        return match
    }

    static func optionalEnumCase<E: CaseIterable>(_ type: E.Type, _ j: J) throws -> E? {
        j.isNull ? nil : try enumCase(type, j)
    }

    static func sms(_ j: J) throws -> Sms {
        Sms(
            id: try j["id"].int64(),
            threadId: try j["threadId"].int64(),
            address: try j["address"].string(),
            body: try j["body"].string(),
            timestampMillis: try j["timestampMillis"].int64(),
            direction: try enumCase(SmsDirection.self, j["direction"]),
            read: try j["read"].bool(),
            simSlot: try j["simSlot"].optionalInt32()
        )
    }

    static func optionalSms(_ j: J) throws -> Sms? { j.isNull ? nil : try sms(j) }

    static func errorInfo(_ j: J) throws -> ErrorInfo? {
        if j.isNull { return nil }
        return ErrorInfo(code: try j["code"].int32(), message: try j["message"].string())
    }

    static func simInfo(_ j: J) throws -> SimInfo {
        SimInfo(
            slot: try j["slot"].int32(),
            carrierName: try j["carrierName"].string(),
            signalLevel: try j["signalLevel"].int32(),
            networkType: try enumCase(NetworkType.self, j["networkType"])
        )
    }

    static func contact(_ j: J) throws -> Contact {
        Contact(
            id: try j["id"].string(),
            displayName: try j["displayName"].string(),
            phones: try list(j["phones"]).map { PhoneNumber(number: try $0["number"].string(), label: try $0["label"].string()) },
            photoJpeg: try j["photoJpeg"].optionalData()
        )
    }

    static func callLogEntry(_ j: J) throws -> CallLogEntry {
        CallLogEntry(
            id: try j["id"].int64(),
            number: try j["number"].string(),
            cachedName: try j["cachedName"].optionalString(),
            timestampMillis: try j["timestampMillis"].int64(),
            durationSec: try j["durationSec"].int32(),
            kind: try enumCase(CallLogKind.self, j["kind"]),
            simSlot: try j["simSlot"].optionalInt32()
        )
    }

    /// A missing repeated field means an empty list.
    static func list(_ j: J) throws -> [J] { j.isNull ? [] : try j.array() }

    static func message(_ j: J) throws -> Message {
        let type = try j["type"].string()
        switch type {
        case "Ping": return .ping
        case "Pong": return .pong
        case "Bye": return .bye(Bye(reason: try enumCase(ByeReason.self, j["reason"])))
        case "ErrorMessage": return .error(ErrorMessage(code: try j["code"].int32(), message: try j["message"].string()))
        case "GatewayStatus":
            return .gatewayStatus(GatewayStatus(
                batteryPercent: try j["batteryPercent"].int32(),
                charging: try j["charging"].bool(),
                sims: try list(j["sims"]).map(simInfo),
                hotspotEnabled: try j["hotspotEnabled"].bool(),
                deviceName: try j["deviceName"].string()
            ))
        case "SmsSyncRequest": return .smsSyncRequest(SmsSyncRequest(sinceMillis: try j["sinceMillis"].int64()))
        case "SmsBatch":
            return .smsBatch(SmsBatch(messages: try list(j["messages"]).map(sms), isLast: try j["isLast"].bool()))
        case "SmsReceived": return .smsReceived(SmsReceived(message: try sms(j["message"])))
        case "SmsSend":
            return .smsSend(SmsSend(
                requestId: try j["requestId"].int64(),
                address: try j["address"].string(),
                body: try j["body"].string(),
                simSlot: try j["simSlot"].optionalInt32()
            ))
        case "SmsSendResult":
            return .smsSendResult(SmsSendResult(
                requestId: try j["requestId"].int64(),
                ok: try j["ok"].bool(),
                error: try errorInfo(j["error"]),
                message: try optionalSms(j["message"])
            ))
        case "ContactsSyncRequest": return .contactsSyncRequest
        case "ContactsBatch":
            return .contactsBatch(ContactsBatch(contacts: try list(j["contacts"]).map(contact), isLast: try j["isLast"].bool()))
        case "CallLogSyncRequest": return .callLogSyncRequest(CallLogSyncRequest(sinceMillis: try j["sinceMillis"].int64()))
        case "CallLogBatch":
            return .callLogBatch(CallLogBatch(entries: try list(j["entries"]).map(callLogEntry), isLast: try j["isLast"].bool()))
        case "CallIncoming":
            return .callIncoming(CallIncoming(
                callId: try j["callId"].string(),
                number: try j["number"].string(),
                simSlot: try j["simSlot"].optionalInt32()
            ))
        case "CallStateChanged":
            return .callStateChanged(CallStateChanged(
                callId: try j["callId"].string(),
                state: try enumCase(CallState.self, j["state"]),
                endReason: try optionalEnumCase(CallEndReason.self, j["endReason"])
            ))
        case "CallAnswer": return .callAnswer(CallAnswer(callId: try j["callId"].string()))
        case "CallReject": return .callReject(CallReject(callId: try j["callId"].string()))
        case "CallEnd": return .callEnd(CallEnd(callId: try j["callId"].string()))
        case "CallDial":
            return .callDial(CallDial(
                requestId: try j["requestId"].int64(),
                number: try j["number"].string(),
                simSlot: try j["simSlot"].optionalInt32()
            ))
        case "CallDialResult":
            return .callDialResult(CallDialResult(
                requestId: try j["requestId"].int64(),
                ok: try j["ok"].bool(),
                callId: try j["callId"].optionalString(),
                error: try errorInfo(j["error"])
            ))
        case "CallDtmf": return .callDtmf(CallDtmf(callId: try j["callId"].string(), digits: try j["digits"].string()))
        case "HotspotSet": return .hotspotSet(HotspotSet(enabled: try j["enabled"].bool()))
        case "HotspotState":
            return .hotspotState(HotspotState(
                enabled: try j["enabled"].bool(),
                ssid: try j["ssid"].optionalString(),
                passphrase: try j["passphrase"].optionalString()
            ))
        case "RingGateway": return .ringGateway(RingGateway(start: try j["start"].bool()))
        case "Unknown":
            let code = try j["typeCode"].int64()
            guard let typeCode = UInt16(exactly: code) else { throw VectorError("\(j.path): typeCode out of range") }
            return .unknown(typeCode: typeCode, body: try j["body"].data())
        default:
            throw VectorError("\(j.path): unknown message type \(type)")
        }
    }
}
