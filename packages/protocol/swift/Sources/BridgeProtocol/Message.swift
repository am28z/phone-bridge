import Foundation

/// The `u16` type code of every message in the version 1 catalogue.
public enum MessageType: UInt16, Sendable, CaseIterable {
    case ping = 0x0001
    case pong = 0x0002
    case bye = 0x0003
    case error = 0x0004
    case gatewayStatus = 0x0100
    case smsSyncRequest = 0x0200
    case smsBatch = 0x0201
    case smsReceived = 0x0202
    case smsSend = 0x0203
    case smsSendResult = 0x0204
    case contactsSyncRequest = 0x0300
    case contactsBatch = 0x0301
    case callLogSyncRequest = 0x0400
    case callLogBatch = 0x0401
    case callIncoming = 0x0500
    case callStateChanged = 0x0501
    case callAnswer = 0x0502
    case callReject = 0x0503
    case callEnd = 0x0504
    case callDial = 0x0505
    case callDialResult = 0x0506
    case callDtmf = 0x0507
    case hotspotSet = 0x0600
    case hotspotState = 0x0601
    case ringGateway = 0x0602
}

/// One message: `u16` type code, then a TLV body.
public enum Message: Equatable, Sendable {
    case ping
    case pong
    case bye(Bye)
    case error(ErrorMessage)
    case gatewayStatus(GatewayStatus)
    case smsSyncRequest(SmsSyncRequest)
    case smsBatch(SmsBatch)
    case smsReceived(SmsReceived)
    case smsSend(SmsSend)
    case smsSendResult(SmsSendResult)
    case contactsSyncRequest
    case contactsBatch(ContactsBatch)
    case callLogSyncRequest(CallLogSyncRequest)
    case callLogBatch(CallLogBatch)
    case callIncoming(CallIncoming)
    case callStateChanged(CallStateChanged)
    case callAnswer(CallAnswer)
    case callReject(CallReject)
    case callEnd(CallEnd)
    case callDial(CallDial)
    case callDialResult(CallDialResult)
    case callDtmf(CallDtmf)
    case hotspotSet(HotspotSet)
    case hotspotState(HotspotState)
    case ringGateway(RingGateway)
    /// A type code this version does not know. The body is kept unparsed and
    /// written back unchanged on encode. Receivers should ignore it.
    case unknown(typeCode: UInt16, body: Data)

    /// The known type, or `nil` for `unknown`.
    public var type: MessageType? {
        switch self {
        case .ping: return .ping
        case .pong: return .pong
        case .bye: return .bye
        case .error: return .error
        case .gatewayStatus: return .gatewayStatus
        case .smsSyncRequest: return .smsSyncRequest
        case .smsBatch: return .smsBatch
        case .smsReceived: return .smsReceived
        case .smsSend: return .smsSend
        case .smsSendResult: return .smsSendResult
        case .contactsSyncRequest: return .contactsSyncRequest
        case .contactsBatch: return .contactsBatch
        case .callLogSyncRequest: return .callLogSyncRequest
        case .callLogBatch: return .callLogBatch
        case .callIncoming: return .callIncoming
        case .callStateChanged: return .callStateChanged
        case .callAnswer: return .callAnswer
        case .callReject: return .callReject
        case .callEnd: return .callEnd
        case .callDial: return .callDial
        case .callDialResult: return .callDialResult
        case .callDtmf: return .callDtmf
        case .hotspotSet: return .hotspotSet
        case .hotspotState: return .hotspotState
        case .ringGateway: return .ringGateway
        case .unknown: return nil
        }
    }

    /// The `u16` type code on the wire.
    public var typeCode: UInt16 {
        if case .unknown(let code, _) = self { return code }
        return type!.rawValue
    }

    /// The canonical encoding: type code, then fields in ascending tag order.
    public func encode() -> Data {
        var out: [UInt8] = [UInt8(truncatingIfNeeded: typeCode >> 8), UInt8(truncatingIfNeeded: typeCode)]
        var w = TLVWriter()
        switch self {
        case .ping, .pong, .contactsSyncRequest: break
        case .bye(let m): m.write(to: &w)
        case .error(let m): m.write(to: &w)
        case .gatewayStatus(let m): m.write(to: &w)
        case .smsSyncRequest(let m): m.write(to: &w)
        case .smsBatch(let m): m.write(to: &w)
        case .smsReceived(let m): m.write(to: &w)
        case .smsSend(let m): m.write(to: &w)
        case .smsSendResult(let m): m.write(to: &w)
        case .contactsBatch(let m): m.write(to: &w)
        case .callLogSyncRequest(let m): m.write(to: &w)
        case .callLogBatch(let m): m.write(to: &w)
        case .callIncoming(let m): m.write(to: &w)
        case .callStateChanged(let m): m.write(to: &w)
        case .callAnswer(let m): m.write(to: &w)
        case .callReject(let m): m.write(to: &w)
        case .callEnd(let m): m.write(to: &w)
        case .callDial(let m): m.write(to: &w)
        case .callDialResult(let m): m.write(to: &w)
        case .callDtmf(let m): m.write(to: &w)
        case .hotspotSet(let m): m.write(to: &w)
        case .hotspotState(let m): m.write(to: &w)
        case .ringGateway(let m): m.write(to: &w)
        case .unknown(_, let body):
            out.append(contentsOf: body)
            return Data(out)
        }
        out.append(contentsOf: w.bytes)
        return Data(out)
    }

    /// Decodes one message. An unknown type code gives `.unknown` instead of an error.
    /// - Throws: `CodecError`.
    public static func decode(_ data: Data) throws -> Message {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { throw CodecError.truncated }
        let code = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        let body = Array(bytes[2...])
        guard let type = MessageType(rawValue: code) else {
            return .unknown(typeCode: code, body: Data(body))
        }
        let r = try TLVReader(body)
        switch type {
        case .ping: return .ping
        case .pong: return .pong
        case .bye: return .bye(try Bye(reader: r))
        case .error: return .error(try ErrorMessage(reader: r))
        case .gatewayStatus: return .gatewayStatus(try GatewayStatus(reader: r))
        case .smsSyncRequest: return .smsSyncRequest(try SmsSyncRequest(reader: r))
        case .smsBatch: return .smsBatch(try SmsBatch(reader: r))
        case .smsReceived: return .smsReceived(try SmsReceived(reader: r))
        case .smsSend: return .smsSend(try SmsSend(reader: r))
        case .smsSendResult: return .smsSendResult(try SmsSendResult(reader: r))
        case .contactsSyncRequest: return .contactsSyncRequest
        case .contactsBatch: return .contactsBatch(try ContactsBatch(reader: r))
        case .callLogSyncRequest: return .callLogSyncRequest(try CallLogSyncRequest(reader: r))
        case .callLogBatch: return .callLogBatch(try CallLogBatch(reader: r))
        case .callIncoming: return .callIncoming(try CallIncoming(reader: r))
        case .callStateChanged: return .callStateChanged(try CallStateChanged(reader: r))
        case .callAnswer: return .callAnswer(try CallAnswer(reader: r))
        case .callReject: return .callReject(try CallReject(reader: r))
        case .callEnd: return .callEnd(try CallEnd(reader: r))
        case .callDial: return .callDial(try CallDial(reader: r))
        case .callDialResult: return .callDialResult(try CallDialResult(reader: r))
        case .callDtmf: return .callDtmf(try CallDtmf(reader: r))
        case .hotspotSet: return .hotspotSet(try HotspotSet(reader: r))
        case .hotspotState: return .hotspotState(try HotspotState(reader: r))
        case .ringGateway: return .ringGateway(try RingGateway(reader: r))
        }
    }
}
