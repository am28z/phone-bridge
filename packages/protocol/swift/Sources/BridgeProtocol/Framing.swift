import Foundation

/// Length-prefixed frames on the L2CAP byte stream: `u32` big-endian length, then the payload.
public enum Framing {
    /// Wraps one payload in a frame.
    /// - Throws: `FrameError.emptyPayload` or `FrameError.payloadTooLarge`.
    public static func encode(_ payload: Data) throws -> Data {
        guard !payload.isEmpty else { throw FrameError.emptyPayload }
        guard payload.count <= ProtocolConstants.maxFramePayload else {
            throw FrameError.payloadTooLarge(length: payload.count)
        }
        var out: [UInt8] = []
        out.reserveCapacity(4 + payload.count)
        Bytes.appendUInt32(UInt32(payload.count), to: &out)
        out.append(contentsOf: payload)
        return Data(out)
    }
}

/// Incremental frame reader. Feed it chunks of any size; each call returns the
/// frames that became complete, in order.
///
/// After an error the reader is poisoned: every later `feed` throws the same
/// error, and the owner must close the channel. Not thread-safe; use it from
/// the one thread that reads the stream.
public final class FrameReader {
    private var buffer: [UInt8] = []
    private var readIndex = 0
    private var failure: FrameError?

    public init() {}

    /// Bytes received but not yet returned as part of a frame.
    public var bufferedByteCount: Int { buffer.count - readIndex }

    public func feed(_ chunk: Data) throws -> [Data] {
        if let failure { throw failure }
        buffer.append(contentsOf: chunk)

        var frames: [Data] = []
        while buffer.count - readIndex >= 4 {
            let length = Int(Bytes.readUInt32(buffer, at: readIndex))
            if length == 0 {
                failure = .emptyPayload
                throw FrameError.emptyPayload
            }
            if length > ProtocolConstants.maxFramePayload {
                let error = FrameError.payloadTooLarge(length: length)
                failure = error
                throw error
            }
            let start = readIndex + 4
            guard buffer.count - start >= length else { break }
            frames.append(Data(buffer[start..<(start + length)]))
            readIndex = start + length
        }

        if readIndex == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readIndex = 0
        } else if readIndex >= 64 * 1024 {
            buffer.removeFirst(readIndex)
            readIndex = 0
        }
        return frames
    }
}
