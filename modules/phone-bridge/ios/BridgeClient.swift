import BridgeProtocol
import Foundation
import UIKit

/// The client core: owns the link (BLE, or TCP to the simulator in development), runs the
/// handshake and message loop, and fans out to the store, CallKit, notifications and Contacts.
/// Everything runs on `queue`.
final class BridgeClient {
  static let shared = BridgeClient()

  enum Connection: String { case unpaired, searching, connecting, connected, disconnected }

  let queue = DispatchQueue(label: "phonebridge.client")
  let store = ClientStore()
  private(set) var connection: Connection = .unpaired
  private var ble: BleCentral?
  private var pump: StreamPump?
  private var reader = FrameReader()
  private var handshake: ClientHandshake?
  private var session: SecureSession?
  private var pairingSecret: Data?
  /// Starts at the current time so IDs stay unique across launches.
  private var nextRequestId = Int64(Date().timeIntervalSince1970 * 1000)
  private var lowBatteryNotified = false
  private var devHost: String?
  private var reconnectWork: DispatchWorkItem?

  lazy var calls = CallManager(queue: queue, log: { [weak self] in self?.log($0) })
  let notifier = Notifier()
  lazy var contacts = ContactsSync(log: { [weak self] in self?.log($0) })

  /// Events to JS: ("state", payload) or ("changed", ["kinds": [...]]) or ("log", ...).
  var emit: ((String, [String: Any]) -> Void)?
  private(set) var logs: [String] = []

  private init() {}

  // MARK: Lifecycle

  /// Called at app launch, including background relaunches by Core Bluetooth.
  func boot() {
    queue.async {
      self.calls.onCommand = { [weak self] cmd in self?.queue.async { self?.handle(cmd) } }
      self.notifier.install()
      self.notifier.onReply = { [weak self] address, text in self?.queue.async { self?.sendSms(address: address, body: text, simSlot: nil) } }
      #if DEBUG
      self.devHost = UserDefaults.standard.string(forKey: "phonebridge.devHost")
      #endif
      if self.store.pairing?.confirmed == true { self.connect() }
    }
  }

  func log(_ line: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    logs.append("\(stamp) \(line)")
    if logs.count > 300 { logs.removeFirst(logs.count - 300) }
    NSLog("[PhoneBridge] %@", line)
    emit?("log", ["line": line])
  }

  private func setConnection(_ c: Connection) {
    guard connection != c else { return }
    let wasConnected = connection == .connected
    connection = c
    emit?("state", stateDictionary())
    // Only an unexpected link loss with a paired gateway counts as "left behind".
    if wasConnected && c == .disconnected && store.pairing?.confirmed == true
      && UserDefaults.standard.object(forKey: "phonebridge.leftBehind") as? Bool ?? true {
      let fa = Locale.preferredLanguages.first?.hasPrefix("fa") == true
      notifier.postAlert(
        id: "left-behind",
        title: fa ? "گوشی اندروید از دسترس خارج شد" : "Android phone out of range",
        body: fa ? "تماس‌ها و پیامک‌ها تا اتصال دوباره به این آیفون نمی‌رسند." : "Calls and messages won't reach this iPhone until it reconnects."
      )
    }
  }

  // MARK: Pairing

  func pair(uri: String) throws {
    let payload = try PairingPayload.parse(uri)
    // A new pairing starts from an empty store so the first sync is complete.
    store.data = ClientStore.Snapshot()
    store.persist()
    store.setPairing(.init(gatewayId: payload.gatewayId, gatewayName: payload.gatewayName,
                           gatewayStaticPublicKey: payload.gatewayStaticPublicKey, confirmed: false))
    pairingSecret = payload.pairingSecret
    disconnect()
    connect()
  }

  func unpair() {
    send(.bye(Bye(reason: .unpaired)))
    store.reset()
    disconnect()
    setConnection(.unpaired)
    emit?("changed", ["kinds": ["messages", "contacts", "callLog", "status"]])
  }

  /// Development: connect over TCP (e.g. "127.0.0.1" with `adb forward tcp:47800 tcp:47800`).
  func setDevHost(_ host: String?) {
    devHost = host
    UserDefaults.standard.set(host, forKey: "phonebridge.devHost")
    if store.pairing != nil {
      // A deliberate switch is not a lost link: go straight to connecting.
      connection = .connecting
      disconnect()
      connect()
    }
  }

  // MARK: Link

  func connect() {
    guard let pairing = store.pairing else { setConnection(.unpaired); return }
    if let host = devHost {
      setConnection(.connecting)
      var input: InputStream?
      var output: OutputStream?
      Stream.getStreamsToHost(withName: host, port: BridgeDefaults.devPort, inputStream: &input, outputStream: &output)
      guard let input, let output else { scheduleReconnect(); return }
      log("tcp: connecting to \(host):\(BridgeDefaults.devPort)")
      attach(input: input, output: output)
      return
    }
    if ble == nil {
      ble = BleCentral(queue: queue, log: { [weak self] in self?.log($0) })
      ble?.onChannel = { [weak self] input, output in self?.attach(input: input, output: output) }
      ble?.onDisconnect = { [weak self] in self?.linkLost() }
    }
    ble?.expectedGatewayId = Data(hex: pairing.gatewayId)
    setConnection(.searching)
    ble?.start()
  }

  func disconnect() {
    reconnectWork?.cancel()
    pump?.onClose = nil
    pump?.close()
    pump = nil
    session = nil
    handshake = nil
    ble?.stop()
  }

  private func attach(input: InputStream, output: OutputStream) {
    queue.async {
      guard let pairing = self.store.pairing else { return }
      self.setConnection(.connecting)
      self.reader = FrameReader()
      let pump = StreamPump(input: input, output: output)
      pump.onData = { [weak self] data in self?.queue.async { self?.received(data) } }
      pump.onClose = { [weak self] _ in self?.queue.async { self?.linkLost() } }
      self.pump = pump
      pump.start()
      do {
        let auth: ClientAuth = pairing.confirmed ? .reconnect : .pairing(secret: self.pairingSecret ?? Data())
        let hs = try ClientHandshake(clientStaticKey: self.store.clientStaticKey(),
                                     gatewayStaticPublicKey: pairing.gatewayStaticPublicKey, auth: auth)
        self.handshake = hs
        pump.write(try Framing.encode(hs.hello))
      } catch {
        self.log("handshake: init failed \(error)")
        pump.close(error)
      }
    }
  }

  private func linkLost() {
    guard pump != nil || session != nil || connection == .connected else { return }
    pump = nil
    session = nil
    handshake = nil
    calls.endAll()
    setConnection(store.pairing == nil ? .unpaired : .disconnected)
    scheduleReconnect()
  }

  private func scheduleReconnect() {
    reconnectWork?.cancel()
    guard store.pairing != nil else { return }
    if devHost == nil { ble?.start(); setConnection(.searching); return }
    let work = DispatchWorkItem { [weak self] in self?.connect() }
    reconnectWork = work
    queue.asyncAfter(deadline: .now() + 3, execute: work)
  }

  // MARK: Receive

  private func received(_ chunk: Data) {
    do {
      for frame in try reader.feed(chunk) {
        if let session {
          handle(try session.openMessage(frame))
        } else if let hs = handshake {
          session = try hs.finish(response: frame)
          handshake = nil
          if var p = store.pairing, !p.confirmed {
            p.confirmed = true
            store.setPairing(p)
            pairingSecret = nil
          }
          log("session: established")
          setConnection(.connected)
          requestSync()
        }
      }
    } catch {
      log("session: error \(error)")
      pump?.close(error)
    }
  }

  private func requestSync() {
    send(.smsSyncRequest(SmsSyncRequest(sinceMillis: store.lastSmsTimestamp)))
    send(.contactsSyncRequest)
    send(.callLogSyncRequest(CallLogSyncRequest(sinceMillis: store.lastCallTimestamp)))
  }

  private func handle(_ message: Message) {
    switch message {
    case .ping:
      send(.pong)
    case .pong:
      break
    case .bye(let bye):
      log("session: bye \(bye.reason)")
      if bye.reason == .unpaired { store.reset(); setConnection(.unpaired) }
      pump?.close()
    case .error(let e):
      log("gateway error \(e.code): \(e.message)")
    case .gatewayStatus(let s):
      store.data.status = .init(s)
      store.persist()
      checkBattery(s)
      emit?("changed", ["kinds": ["status"]])
    case .smsBatch(let batch):
      store.upsert(batch.messages.map(ClientStore.StoredSms.init))
      if batch.isLast { store.persist(); emit?("changed", ["kinds": ["messages"]]) }
    case .smsReceived(let r):
      let sms = ClientStore.StoredSms(r.message)
      store.upsert([sms])
      store.persist()
      emit?("changed", ["kinds": ["messages"]])
      if sms.direction == "in" {
        notifier.postSms(threadId: sms.threadId, address: sms.address,
                         senderName: displayName(for: sms.address), body: sms.body, messageId: sms.id)
      }
    case .smsSendResult(let r):
      if let m = r.message { store.upsert([.init(m)]) }
      store.data.messages.removeAll { $0.id == "local-\(r.requestId)" && r.message != nil }
      if !r.ok, let i = store.data.messages.firstIndex(where: { $0.id == "local-\(r.requestId)" }) {
        store.data.messages[i].status = "failed"
      }
      store.persist()
      emit?("changed", ["kinds": ["messages"]])
    case .contactsBatch(let batch):
      if batch.contacts.isEmpty == false || batch.isLast {
        pendingContacts.append(contentsOf: batch.contacts.map(ClientStore.StoredContact.init))
      }
      if batch.isLast {
        store.data.contacts = pendingContacts
        pendingContacts = []
        store.persist()
        emit?("changed", ["kinds": ["contacts"]])
        if UserDefaults.standard.object(forKey: "phonebridge.syncContacts") as? Bool ?? true {
          contacts.sync(store.data.contacts)
        }
      }
    case .callLogBatch(let batch):
      store.upsert(calls: batch.entries.map(ClientStore.StoredCall.init))
      if batch.isLast { store.persist(); emit?("changed", ["kinds": ["callLog"]]) }
    case .callIncoming(let c):
      calls.reportIncoming(callId: c.callId, number: c.number)
    case .callStateChanged(let s):
      calls.stateChanged(callId: s.callId,
                         active: s.state == .active,
                         ended: s.state == .ended,
                         remoteEnded: s.endReason == .remoteHangup,
                         answeredElsewhere: s.endReason == .answeredOnGateway,
                         declinedElsewhere: s.endReason == .declinedOnGateway)
      if s.state == .ended { send(.callLogSyncRequest(CallLogSyncRequest(sinceMillis: store.lastCallTimestamp))) }
    case .callDialResult(let r):
      calls.dialResult(ok: r.ok, callId: r.callId)
    case .hotspotState(let h):
      store.data.status?.hotspotEnabled = h.enabled
      emit?("changed", ["kinds": ["status"]])
    default:
      log("session: unhandled \(message)")
    }
  }

  private var pendingContacts: [ClientStore.StoredContact] = []

  /// Name for a number: the iPhone's Contacts first, then the contacts synced from the gateway
  /// (matched on the last 10 digits), then the number itself in international format.
  private func displayName(for address: String) -> String? {
    if let name = contacts.name(for: address) { return name }
    let key = String(address.filter(\.isNumber).suffix(10))
    if key.count == 10, let match = store.data.contacts.first(where: { c in
      c.phones.contains { String(($0["number"] ?? "").filter(\.isNumber).suffix(10)) == key }
    }) {
      return match.displayName
    }
    let digits = address.filter(\.isNumber)
    if digits.hasPrefix("09"), digits.count == 11 {
      let d = Array(digits.dropFirst())
      return "+98 \(String(d[0..<3])) \(String(d[3..<6])) \(String(d[6...]))"
    }
    return nil
  }

  private func checkBattery(_ s: GatewayStatus) {
    let enabled = UserDefaults.standard.object(forKey: "phonebridge.lowBattery") as? Bool ?? true
    if s.batteryPercent > 25 || s.charging { lowBatteryNotified = false; return }
    guard enabled, !lowBatteryNotified, s.batteryPercent <= 20 else { return }
    lowBatteryNotified = true
    let fa = Locale.preferredLanguages.first?.hasPrefix("fa") == true
    notifier.postAlert(
      id: "low-battery",
      title: fa ? "باتری گوشی اندروید کم است" : "Android phone battery low",
      body: fa ? "\(s.batteryPercent)٪ باقی مانده. شارژش کنید تا تماس‌ها قطع نشوند." : "\(s.batteryPercent)% left. Charge it so calls keep coming through."
    )
  }

  // MARK: Send

  private func send(_ message: Message) {
    guard let session, let pump else { return }
    do { pump.write(try Framing.encode(try session.seal(message))) } catch { log("send failed \(error)") }
  }

  private func requestId() -> Int64 { defer { nextRequestId += 1 }; return nextRequestId }

  func sendSms(address: String, body: String, simSlot: Int32?) {
    let id = requestId()
    let local = ClientStore.StoredSms(id: "local-\(id)", threadId: store.data.messages.last(where: { $0.address == address })?.threadId ?? "t-\(address)",
                                      address: address, body: body, timestamp: Int64(Date().timeIntervalSince1970 * 1000),
                                      direction: "out", read: true, simSlot: simSlot, status: connection == .connected ? "sending" : "failed")
    store.upsert([local])
    emit?("changed", ["kinds": ["messages"]])
    send(.smsSend(SmsSend(requestId: id, address: address, body: body, simSlot: simSlot)))
  }

  func markRead(threadId: String) {
    var changed = false
    for i in store.data.messages.indices where store.data.messages[i].threadId == threadId && !store.data.messages[i].read {
      store.data.messages[i].read = true
      changed = true
    }
    if changed { store.persist(); emit?("changed", ["kinds": ["messages"]]) }
  }

  func deleteThread(_ threadId: String) {
    store.data.messages.removeAll { $0.threadId == threadId }
    store.persist()
    emit?("changed", ["kinds": ["messages"]])
  }

  func dial(_ number: String) { DispatchQueue.main.async { self.calls.startCall(number: number) } }
  func setHotspot(_ on: Bool) { send(.hotspotSet(HotspotSet(enabled: on))) }
  func ringGateway(_ start: Bool) { send(.ringGateway(RingGateway(start: start))) }
  func syncAll() { requestSync() }

  private func handle(_ cmd: CallManager.Command) {
    switch cmd {
    case .answer(let id): send(.callAnswer(CallAnswer(callId: id)))
    case .reject(let id): send(.callReject(CallReject(callId: id)))
    case .end(let id): send(.callEnd(CallEnd(callId: id)))
    case .dial(let number): send(.callDial(CallDial(requestId: requestId(), number: number)))
    case .dtmf(let id, let digits): send(.callDtmf(CallDtmf(callId: id, digits: digits)))
    }
  }

  // MARK: Snapshot for JS

  func stateDictionary() -> [String: Any] {
    var d: [String: Any] = ["connection": connection.rawValue]
    if let p = store.pairing { d["gatewayName"] = p.gatewayName; d["paired"] = p.confirmed }
    return d
  }

  func snapshot() -> [String: Any] {
    var d = stateDictionary()
    d["messages"] = store.data.messages.map(\.dictionary)
    d["contacts"] = store.data.contacts.map(\.dictionary)
    d["callLog"] = store.data.callLog.map(\.dictionary)
    if let s = store.data.status { d["gateway"] = s.dictionary }
    return d
  }
}
