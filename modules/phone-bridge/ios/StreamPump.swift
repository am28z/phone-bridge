import Foundation

/// Reads and writes a pair of Foundation streams (an L2CAP channel or a TCP socket) on a
/// dedicated thread with its own run loop. Callbacks arrive on that thread.
final class StreamPump: NSObject, StreamDelegate {
  private let input: InputStream
  private let output: OutputStream
  private var pending = Data()
  private var thread: Thread?
  private let lock = NSLock()
  private var closed = false

  var onData: ((Data) -> Void)?
  var onClose: ((Error?) -> Void)?

  init(input: InputStream, output: OutputStream) {
    self.input = input
    self.output = output
  }

  func start() {
    let t = Thread { [weak self] in
      guard let self else { return }
      self.input.delegate = self
      self.output.delegate = self
      self.input.schedule(in: .current, forMode: .default)
      self.output.schedule(in: .current, forMode: .default)
      self.input.open()
      self.output.open()
      while !self.isClosed {
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.25))
      }
    }
    t.name = "phonebridge.stream"
    t.qualityOfService = .userInitiated
    thread = t
    t.start()
  }

  private var isClosed: Bool {
    lock.lock(); defer { lock.unlock() }
    return closed
  }

  func write(_ data: Data) {
    lock.lock()
    pending.append(data)
    lock.unlock()
    if let thread {
      perform(#selector(flush), on: thread, with: nil, waitUntilDone: false)
    }
  }

  @objc private func flush() {
    lock.lock()
    defer { lock.unlock() }
    while !pending.isEmpty && output.hasSpaceAvailable {
      let written = pending.withUnsafeBytes { raw -> Int in
        guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
        return output.write(base, maxLength: pending.count)
      }
      if written <= 0 { break }
      pending.removeFirst(written)
    }
  }

  func close(_ error: Error? = nil) {
    lock.lock()
    if closed { lock.unlock(); return }
    closed = true
    lock.unlock()
    input.close()
    output.close()
    onClose?(error)
  }

  func stream(_ stream: Stream, handle event: Stream.Event) {
    switch event {
    case .hasBytesAvailable:
      var buffer = [UInt8](repeating: 0, count: 4096)
      while input.hasBytesAvailable {
        let n = input.read(&buffer, maxLength: buffer.count)
        if n <= 0 { break }
        onData?(Data(buffer[0..<n]))
      }
    case .hasSpaceAvailable:
      flush()
    case .errorOccurred:
      close(stream.streamError)
    case .endEncountered:
      close(nil)
    default:
      break
    }
  }
}
