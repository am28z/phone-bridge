// A headless Phone Bridge client for testing the Android gateway without an iPhone.
//
// It speaks the real protocol over the gateway's development TCP link (debug builds only;
// run `adb forward tcp:47800 tcp:47800` first) and takes commands on standard input, one per
// line, so a shell script can interleave them with `adb emu` commands:
//
//   pair <phonebridge://pair?...>   remember the gateway from a pairing link
//   connect | disconnect            open or drop the link (drop = what a lost link looks like)
//   wait <seconds>                  keep printing what arrives
//   sms <requestId> <address> <text...>
//   dial <requestId> <number>
//   answer <callId|last> | reject <callId|last> | end <callId|last>
//   ping
//
// Every message from the gateway is printed as one line. Message bodies are not printed.
import BridgeProtocol
import Foundation

struct Saved: Codable {
  var clientPrivateKey: Data
  var gatewayPublicKey: Data
  var pairingSecret: Data?
  var confirmed: Bool
}

let statePath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "gateway-test-client.json"
var saved: Saved? = (try? Data(contentsOf: URL(fileURLWithPath: statePath))).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
func persist() { if let saved, let data = try? JSONEncoder().encode(saved) { try? data.write(to: URL(fileURLWithPath: statePath)) } }

let stamp: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()
let printLock = NSLock()
func say(_ line: String) {
  printLock.lock(); defer { printLock.unlock() }
  print("\(stamp.string(from: Date())) \(line)")
  fflush(stdout)
}

final class Client {
  private var fd: Int32 = -1
  private var session: SecureSession?
  private var reader: Thread?
  private let lock = NSLock()
  var lastCallId: String?

  func connect() {
    guard let state = saved else { say("! not paired"); return }
    disconnect()
    let sock = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(47800).bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let ok = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard ok == 0 else { say("! connect failed (errno \(errno))"); close(sock); return }
    do {
      let key = try X25519KeyPair(privateKey: state.clientPrivateKey)
      let auth: ClientAuth = state.confirmed ? .reconnect : .pairing(secret: state.pairingSecret ?? Data())
      let handshake = try ClientHandshake(clientStaticKey: key, gatewayStaticPublicKey: state.gatewayPublicKey, auth: auth)
      try writeAll(sock, try Framing.encode(handshake.hello))
      let frames = FrameReader()
      var first: Data?
      var buffer = [UInt8](repeating: 0, count: 8192)
      while first == nil {
        let n = read(sock, &buffer, buffer.count)
        guard n > 0 else { say("! link closed during the handshake"); close(sock); return }
        first = try frames.feed(Data(buffer[0..<n])).first
      }
      let session = try handshake.finish(response: first!)
      lock.lock(); fd = sock; self.session = session; lock.unlock()
      if saved?.confirmed == false { saved?.confirmed = true; saved?.pairingSecret = nil; persist() }
      say("connected")
      // The gateway relays calls only after the client's first envelope.
      send(.ping)
      let thread = Thread { [weak self] in self?.readLoop(sock, session, frames) }
      thread.start()
      reader = thread
    } catch {
      say("! handshake failed: \(error)")
      close(sock)
    }
  }

  func disconnect() {
    lock.lock()
    let old = fd
    fd = -1
    session = nil
    lock.unlock()
    if old >= 0 { shutdown(old, SHUT_RDWR); close(old); say("disconnected") }
  }

  func send(_ message: Message) {
    lock.lock(); let sock = fd; let session = self.session; lock.unlock()
    guard sock >= 0, let session else { say("! not connected"); return }
    do { try writeAll(sock, try Framing.encode(try session.seal(message))) } catch { say("! send failed: \(error)") }
  }

  private func writeAll(_ sock: Int32, _ data: Data) throws {
    var sent = 0
    try data.withUnsafeBytes { raw in
      while sent < data.count {
        let n = write(sock, raw.baseAddress!.advanced(by: sent), data.count - sent)
        if n <= 0 { throw POSIXError(.EPIPE) }
        sent += n
      }
    }
  }

  private func readLoop(_ sock: Int32, _ session: SecureSession, _ frames: FrameReader) {
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
      let n = read(sock, &buffer, buffer.count)
      if n <= 0 { break }
      guard let list = try? frames.feed(Data(buffer[0..<n])) else { break }
      for frame in list {
        guard let message = try? session.openMessage(frame) else { say("! could not open a frame"); continue }
        describe(message)
      }
    }
    lock.lock(); let current = fd == sock; lock.unlock()
    if current { say("link closed by the gateway") }
  }

  private func describe(_ message: Message) {
    switch message {
    case .pong: say("< pong")
    case .ping: say("< ping"); send(.pong)
    case .gatewayStatus: say("< status")
    case .callIncoming(let c): lastCallId = c.callId; say("< callIncoming id=\(c.callId) numberDigits=\(c.number.count)")
    case .callStateChanged(let s): say("< callState id=\(s.callId) state=\(s.state)")
    case .callDialResult(let r): if let id = r.callId { lastCallId = id }; say("< dialResult request=\(r.requestId) ok=\(r.ok) id=\(r.callId ?? "-")")
    case .smsSendResult(let r): say("< smsSendResult request=\(r.requestId) ok=\(r.ok)")
    case .smsReceived: say("< smsReceived")
    case .smsBatch(let b): say("< smsBatch count=\(b.messages.count) last=\(b.isLast)")
    case .bye(let b): say("< bye \(b.reason)")
    default: say("< \(String(describing: message).prefix(24))")
    }
  }
}

let client = Client()
while let line = readLine() {
  let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true).map(String.init)
  guard let command = parts.first else { continue }
  func callId(_ i: Int) -> String { (parts.count > i && parts[i] != "last") ? parts[i] : (client.lastCallId ?? "none") }
  switch command {
  case "pair":
    do {
      let payload = try PairingPayload.parse(parts[1])
      saved = Saved(clientPrivateKey: X25519KeyPair.generate().privateKey, gatewayPublicKey: payload.gatewayStaticPublicKey,
                    pairingSecret: payload.pairingSecret, confirmed: false)
      persist()
      say("pairing link accepted")
    } catch { say("! bad pairing link: \(error)") }
  case "connect": client.connect()
  case "disconnect": client.disconnect()
  case "wait": Thread.sleep(forTimeInterval: Double(parts.count > 1 ? parts[1] : "1") ?? 1)
  case "ping": client.send(.ping)
  case "sms" where parts.count >= 4:
    say("> sms request=\(parts[1])")
    client.send(.smsSend(SmsSend(requestId: Int64(parts[1]) ?? 0, address: parts[2], body: parts[3])))
  case "dial" where parts.count >= 3:
    say("> dial request=\(parts[1])")
    client.send(.callDial(CallDial(requestId: Int64(parts[1]) ?? 0, number: parts[2])))
  case "answer": say("> answer \(callId(1))"); client.send(.callAnswer(CallAnswer(callId: callId(1))))
  case "reject": say("> reject \(callId(1))"); client.send(.callReject(CallReject(callId: callId(1))))
  case "end": say("> end \(callId(1))"); client.send(.callEnd(CallEnd(callId: callId(1))))
  default: say("! unknown command: \(command)")
  }
}
client.disconnect()
