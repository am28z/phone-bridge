import Foundation

// Message payloads and nested messages from the PROTOCOL.md catalogue.
// Field order in each `write(to:)` is ascending tag order.

// MARK: - Nested messages

public struct SimInfo: Equatable, Sendable, TLVBody {
    public var slot: Int32
    public var carrierName: String
    /// 0 to 4.
    public var signalLevel: Int32
    public var networkType: NetworkType

    public init(slot: Int32, carrierName: String, signalLevel: Int32, networkType: NetworkType) {
        self.slot = slot
        self.carrierName = carrierName
        self.signalLevel = signalLevel
        self.networkType = networkType
    }

    func write(to w: inout TLVWriter) {
        w.int32(1, slot)
        w.string(2, carrierName)
        w.int32(3, signalLevel)
        w.enumValue(4, networkType)
    }

    init(reader r: TLVReader) throws {
        slot = try r.int32(1)
        carrierName = try r.string(2)
        signalLevel = try r.int32(3)
        networkType = try r.enumValue(4)
    }
}

public struct Sms: Equatable, Sendable, TLVBody {
    public var id: Int64
    public var threadId: Int64
    public var address: String
    public var body: String
    public var timestampMillis: Int64
    public var direction: SmsDirection
    public var read: Bool
    public var simSlot: Int32?

    public init(
        id: Int64, threadId: Int64, address: String, body: String, timestampMillis: Int64,
        direction: SmsDirection, read: Bool, simSlot: Int32? = nil
    ) {
        self.id = id
        self.threadId = threadId
        self.address = address
        self.body = body
        self.timestampMillis = timestampMillis
        self.direction = direction
        self.read = read
        self.simSlot = simSlot
    }

    func write(to w: inout TLVWriter) {
        w.int64(1, id)
        w.int64(2, threadId)
        w.string(3, address)
        w.string(4, body)
        w.int64(5, timestampMillis)
        w.enumValue(6, direction)
        w.bool(7, read)
        w.int32(8, simSlot)
    }

    init(reader r: TLVReader) throws {
        id = try r.int64(1)
        threadId = try r.int64(2)
        address = try r.string(3)
        body = try r.string(4)
        timestampMillis = try r.int64(5)
        direction = try r.enumValue(6)
        read = try r.bool(7)
        simSlot = try r.optionalInt32(8)
    }
}

public struct ErrorInfo: Equatable, Sendable, TLVBody {
    /// See `ErrorCodes`.
    public var code: Int32
    /// For logs, not for the UI.
    public var message: String

    public init(code: Int32, message: String) {
        self.code = code
        self.message = message
    }

    func write(to w: inout TLVWriter) {
        w.int32(1, code)
        w.string(2, message)
    }

    init(reader r: TLVReader) throws {
        code = try r.int32(1)
        message = try r.string(2)
    }
}

public struct PhoneNumber: Equatable, Sendable, TLVBody {
    public var number: String
    /// `mobile`, `home`, `work`, `main`, `homeFax`, `workFax`, `pager`, `other`, or a custom label.
    public var label: String

    public init(number: String, label: String) {
        self.number = number
        self.label = label
    }

    func write(to w: inout TLVWriter) {
        w.string(1, number)
        w.string(2, label)
    }

    init(reader r: TLVReader) throws {
        number = try r.string(1)
        label = try r.string(2)
    }
}

public struct Contact: Equatable, Sendable, TLVBody {
    /// Android contact lookup key.
    public var id: String
    public var displayName: String
    public var phones: [PhoneNumber]
    public var photoJpeg: Data?

    public init(id: String, displayName: String, phones: [PhoneNumber], photoJpeg: Data? = nil) {
        self.id = id
        self.displayName = displayName
        self.phones = phones
        self.photoJpeg = photoJpeg
    }

    func write(to w: inout TLVWriter) {
        w.string(1, id)
        w.string(2, displayName)
        w.repeated(3, phones)
        w.bytes(4, photoJpeg)
    }

    init(reader r: TLVReader) throws {
        id = try r.string(1)
        displayName = try r.string(2)
        phones = try r.repeated(3)
        photoJpeg = try r.optionalBytes(4)
    }
}

public struct CallLogEntry: Equatable, Sendable, TLVBody {
    public var id: Int64
    public var number: String
    public var cachedName: String?
    public var timestampMillis: Int64
    public var durationSec: Int32
    public var kind: CallLogKind
    public var simSlot: Int32?

    public init(
        id: Int64, number: String, cachedName: String? = nil, timestampMillis: Int64,
        durationSec: Int32, kind: CallLogKind, simSlot: Int32? = nil
    ) {
        self.id = id
        self.number = number
        self.cachedName = cachedName
        self.timestampMillis = timestampMillis
        self.durationSec = durationSec
        self.kind = kind
        self.simSlot = simSlot
    }

    func write(to w: inout TLVWriter) {
        w.int64(1, id)
        w.string(2, number)
        w.string(3, cachedName)
        w.int64(4, timestampMillis)
        w.int32(5, durationSec)
        w.enumValue(6, kind)
        w.int32(7, simSlot)
    }

    init(reader r: TLVReader) throws {
        id = try r.int64(1)
        number = try r.string(2)
        cachedName = try r.optionalString(3)
        timestampMillis = try r.int64(4)
        durationSec = try r.int32(5)
        kind = try r.enumValue(6)
        simSlot = try r.optionalInt32(7)
    }
}

// MARK: - Session

public struct Bye: Equatable, Sendable, TLVBody {
    public var reason: ByeReason

    public init(reason: ByeReason) { self.reason = reason }

    func write(to w: inout TLVWriter) { w.enumValue(1, reason) }
    init(reader r: TLVReader) throws { reason = try r.enumValue(1) }
}

public struct ErrorMessage: Equatable, Sendable, TLVBody {
    /// See `ErrorCodes`.
    public var code: Int32
    public var message: String

    public init(code: Int32, message: String) {
        self.code = code
        self.message = message
    }

    func write(to w: inout TLVWriter) {
        w.int32(1, code)
        w.string(2, message)
    }

    init(reader r: TLVReader) throws {
        code = try r.int32(1)
        message = try r.string(2)
    }
}

// MARK: - Status

public struct GatewayStatus: Equatable, Sendable, TLVBody {
    /// 0 to 100.
    public var batteryPercent: Int32
    public var charging: Bool
    public var sims: [SimInfo]
    public var hotspotEnabled: Bool
    public var deviceName: String

    public init(batteryPercent: Int32, charging: Bool, sims: [SimInfo], hotspotEnabled: Bool, deviceName: String) {
        self.batteryPercent = batteryPercent
        self.charging = charging
        self.sims = sims
        self.hotspotEnabled = hotspotEnabled
        self.deviceName = deviceName
    }

    func write(to w: inout TLVWriter) {
        w.int32(1, batteryPercent)
        w.bool(2, charging)
        w.repeated(3, sims)
        w.bool(4, hotspotEnabled)
        w.string(5, deviceName)
    }

    init(reader r: TLVReader) throws {
        batteryPercent = try r.int32(1)
        charging = try r.bool(2)
        sims = try r.repeated(3)
        hotspotEnabled = try r.bool(4)
        deviceName = try r.string(5)
    }
}

// MARK: - SMS

public struct SmsSyncRequest: Equatable, Sendable, TLVBody {
    public var sinceMillis: Int64

    public init(sinceMillis: Int64) { self.sinceMillis = sinceMillis }

    func write(to w: inout TLVWriter) { w.int64(1, sinceMillis) }
    init(reader r: TLVReader) throws { sinceMillis = try r.int64(1) }
}

public struct SmsBatch: Equatable, Sendable, TLVBody {
    public var messages: [Sms]
    public var isLast: Bool

    public init(messages: [Sms], isLast: Bool) {
        self.messages = messages
        self.isLast = isLast
    }

    func write(to w: inout TLVWriter) {
        w.repeated(1, messages)
        w.bool(2, isLast)
    }

    init(reader r: TLVReader) throws {
        messages = try r.repeated(1)
        isLast = try r.bool(2)
    }
}

public struct SmsReceived: Equatable, Sendable, TLVBody {
    public var message: Sms

    public init(message: Sms) { self.message = message }

    func write(to w: inout TLVWriter) { w.message(1, message) }
    init(reader r: TLVReader) throws { message = try r.message(1) }
}

public struct SmsSend: Equatable, Sendable, TLVBody {
    public var requestId: Int64
    public var address: String
    public var body: String
    public var simSlot: Int32?

    public init(requestId: Int64, address: String, body: String, simSlot: Int32? = nil) {
        self.requestId = requestId
        self.address = address
        self.body = body
        self.simSlot = simSlot
    }

    func write(to w: inout TLVWriter) {
        w.int64(1, requestId)
        w.string(2, address)
        w.string(3, body)
        w.int32(4, simSlot)
    }

    init(reader r: TLVReader) throws {
        requestId = try r.int64(1)
        address = try r.string(2)
        body = try r.string(3)
        simSlot = try r.optionalInt32(4)
    }
}

public struct SmsSendResult: Equatable, Sendable, TLVBody {
    public var requestId: Int64
    public var ok: Bool
    public var error: ErrorInfo?
    public var message: Sms?

    public init(requestId: Int64, ok: Bool, error: ErrorInfo? = nil, message: Sms? = nil) {
        self.requestId = requestId
        self.ok = ok
        self.error = error
        self.message = message
    }

    func write(to w: inout TLVWriter) {
        w.int64(1, requestId)
        w.bool(2, ok)
        w.message(3, error)
        w.message(4, message)
    }

    init(reader r: TLVReader) throws {
        requestId = try r.int64(1)
        ok = try r.bool(2)
        error = try r.optionalMessage(3)
        message = try r.optionalMessage(4)
    }
}

// MARK: - Contacts

public struct ContactsBatch: Equatable, Sendable, TLVBody {
    public var contacts: [Contact]
    public var isLast: Bool

    public init(contacts: [Contact], isLast: Bool) {
        self.contacts = contacts
        self.isLast = isLast
    }

    func write(to w: inout TLVWriter) {
        w.repeated(1, contacts)
        w.bool(2, isLast)
    }

    init(reader r: TLVReader) throws {
        contacts = try r.repeated(1)
        isLast = try r.bool(2)
    }
}

// MARK: - Call log

public struct CallLogSyncRequest: Equatable, Sendable, TLVBody {
    public var sinceMillis: Int64

    public init(sinceMillis: Int64) { self.sinceMillis = sinceMillis }

    func write(to w: inout TLVWriter) { w.int64(1, sinceMillis) }
    init(reader r: TLVReader) throws { sinceMillis = try r.int64(1) }
}

public struct CallLogBatch: Equatable, Sendable, TLVBody {
    public var entries: [CallLogEntry]
    public var isLast: Bool

    public init(entries: [CallLogEntry], isLast: Bool) {
        self.entries = entries
        self.isLast = isLast
    }

    func write(to w: inout TLVWriter) {
        w.repeated(1, entries)
        w.bool(2, isLast)
    }

    init(reader r: TLVReader) throws {
        entries = try r.repeated(1)
        isLast = try r.bool(2)
    }
}

// MARK: - Calls

public struct CallIncoming: Equatable, Sendable, TLVBody {
    public var callId: String
    public var number: String
    public var simSlot: Int32?

    public init(callId: String, number: String, simSlot: Int32? = nil) {
        self.callId = callId
        self.number = number
        self.simSlot = simSlot
    }

    func write(to w: inout TLVWriter) {
        w.string(1, callId)
        w.string(2, number)
        w.int32(3, simSlot)
    }

    init(reader r: TLVReader) throws {
        callId = try r.string(1)
        number = try r.string(2)
        simSlot = try r.optionalInt32(3)
    }
}

public struct CallStateChanged: Equatable, Sendable, TLVBody {
    public var callId: String
    public var state: CallState
    /// Present only when `state` is `ended`.
    public var endReason: CallEndReason?

    public init(callId: String, state: CallState, endReason: CallEndReason? = nil) {
        self.callId = callId
        self.state = state
        self.endReason = endReason
    }

    func write(to w: inout TLVWriter) {
        w.string(1, callId)
        w.enumValue(2, state)
        w.enumValue(3, endReason)
    }

    init(reader r: TLVReader) throws {
        callId = try r.string(1)
        state = try r.enumValue(2)
        endReason = try r.optionalEnum(3)
    }
}

/// Shared layout of `CallAnswer`, `CallReject`, and `CallEnd`.
public struct CallAnswer: Equatable, Sendable, TLVBody {
    public var callId: String
    public init(callId: String) { self.callId = callId }
    func write(to w: inout TLVWriter) { w.string(1, callId) }
    init(reader r: TLVReader) throws { callId = try r.string(1) }
}

public struct CallReject: Equatable, Sendable, TLVBody {
    public var callId: String
    public init(callId: String) { self.callId = callId }
    func write(to w: inout TLVWriter) { w.string(1, callId) }
    init(reader r: TLVReader) throws { callId = try r.string(1) }
}

public struct CallEnd: Equatable, Sendable, TLVBody {
    public var callId: String
    public init(callId: String) { self.callId = callId }
    func write(to w: inout TLVWriter) { w.string(1, callId) }
    init(reader r: TLVReader) throws { callId = try r.string(1) }
}

public struct CallDial: Equatable, Sendable, TLVBody {
    public var requestId: Int64
    public var number: String
    public var simSlot: Int32?

    public init(requestId: Int64, number: String, simSlot: Int32? = nil) {
        self.requestId = requestId
        self.number = number
        self.simSlot = simSlot
    }

    func write(to w: inout TLVWriter) {
        w.int64(1, requestId)
        w.string(2, number)
        w.int32(3, simSlot)
    }

    init(reader r: TLVReader) throws {
        requestId = try r.int64(1)
        number = try r.string(2)
        simSlot = try r.optionalInt32(3)
    }
}

public struct CallDialResult: Equatable, Sendable, TLVBody {
    public var requestId: Int64
    public var ok: Bool
    public var callId: String?
    public var error: ErrorInfo?

    public init(requestId: Int64, ok: Bool, callId: String? = nil, error: ErrorInfo? = nil) {
        self.requestId = requestId
        self.ok = ok
        self.callId = callId
        self.error = error
    }

    func write(to w: inout TLVWriter) {
        w.int64(1, requestId)
        w.bool(2, ok)
        w.string(3, callId)
        w.message(4, error)
    }

    init(reader r: TLVReader) throws {
        requestId = try r.int64(1)
        ok = try r.bool(2)
        callId = try r.optionalString(3)
        error = try r.optionalMessage(4)
    }
}

public struct CallDtmf: Equatable, Sendable, TLVBody {
    public var callId: String
    /// Characters from `0-9 * #`.
    public var digits: String

    public init(callId: String, digits: String) {
        self.callId = callId
        self.digits = digits
    }

    func write(to w: inout TLVWriter) {
        w.string(1, callId)
        w.string(2, digits)
    }

    init(reader r: TLVReader) throws {
        callId = try r.string(1)
        digits = try r.string(2)
    }
}

// MARK: - Device

public struct HotspotSet: Equatable, Sendable, TLVBody {
    public var enabled: Bool
    public init(enabled: Bool) { self.enabled = enabled }
    func write(to w: inout TLVWriter) { w.bool(1, enabled) }
    init(reader r: TLVReader) throws { enabled = try r.bool(1) }
}

public struct HotspotState: Equatable, Sendable, TLVBody {
    public var enabled: Bool
    public var ssid: String?
    public var passphrase: String?

    public init(enabled: Bool, ssid: String? = nil, passphrase: String? = nil) {
        self.enabled = enabled
        self.ssid = ssid
        self.passphrase = passphrase
    }

    func write(to w: inout TLVWriter) {
        w.bool(1, enabled)
        w.string(2, ssid)
        w.string(3, passphrase)
    }

    init(reader r: TLVReader) throws {
        enabled = try r.bool(1)
        ssid = try r.optionalString(2)
        passphrase = try r.optionalString(3)
    }
}

public struct RingGateway: Equatable, Sendable, TLVBody {
    public var start: Bool
    public init(start: Bool) { self.start = start }
    func write(to w: inout TLVWriter) { w.bool(1, start) }
    init(reader r: TLVReader) throws { start = try r.bool(1) }
}
