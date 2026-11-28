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
  private var callsEndWork: DispatchWorkItem?
  // Phase 2 call audio: the second L2CAP channel.
  private var audioPump: StreamPump?
  private var audioReader = FrameReader()
  private var audioCrypto: AudioChannelCrypto?
  private lazy var opus = OpusDecoder()
  private var audioPackets = 0
  private var audioStatPeak: Int16 = 0
  /// Diagnostic reverse link; see LinkProbe.
  private var probe: LinkProbe?
  /// What the UI is told. The Bluetooth link drops for a second or two now and then and comes
  /// straight back; the UI keeps showing "connected" through such a blip.
  private var shownConnection: Connection = .unpaired
  private var showWork: DispatchWorkItem?
  private static let blipGrace: TimeInterval = 4
  /// Commands issued while the link is down; sent, in order, when it returns in time.
  private var outbox: [(at: Date, message: Message)] = []
  private static let outboxLifetime: TimeInterval = 20
  /// Commands written to the link a moment ago. A dead link takes up to the supervision
  /// timeout to notice, and what was written meanwhile is lost with it, so these go out again
  /// after the reconnect. The gateway ignores a request it already carried out.
  private var recentCommands: [(at: Date, message: Message)] = []
  private static let resendWindow: TimeInterval = 7
  /// True while the running SMS sync only fetches what arrived since the last one, so new
  /// incoming messages in it were missed live and still deserve a notification.
  private var notifySyncedSms = false

  lazy var calls = CallManager(queue: queue, log: { [weak self] in self?.log($0) })
  let notifier = Notifier()
  lazy var contacts = ContactsSync(log: { [weak self] in self?.log($0) })
  lazy var iphoneContacts: IphoneContacts = {
    let c = IphoneContacts()
    c.onChange = { [weak self] in self?.queue.async { self?.emit?("changed", ["kinds": ["contacts"]]) } }
    return c
  }()

  /// Events to JS: ("state", payload) or ("changed", ["kinds": [...]]) or ("log", ...).
  var emit: ((String, [String: Any]) -> Void)?
  private(set) var logs: [String] = []

  private init() {}

  // MARK: Lifecycle

  /// Called at app launch, including background relaunches by Core Bluetooth.
  func boot() {
    queue.async {
      self.calls.onCommand = { [weak self] cmd in self?.queue.async { self?.handle(cmd) } }
      self.calls.onCallChanged = { [weak self] in
        guard let self else { return }
        self.emit?("state", self.stateDictionary())
      }
      self.notifier.install()
      self.notifier.onReply = { [weak self] address, text in self?.queue.async { self?.sendSms(address: address, body: text, simSlot: nil) } }
      #if DEBUG
      self.devHost = UserDefaults.standard.string(forKey: "phonebridge.devHost")
      #endif
      self.log("app: launched (\(BleCentral.appStateName()))")
      if LinkProbe.isEnabled {
        self.probe = LinkProbe(queue: self.queue, log: { [weak self] in self?.log($0) })
        self.watchRadio()
      }
      if self.store.pairing?.confirmed == true { self.connect() }
    }
    let center = NotificationCenter.default
    center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
      self?.queue.async { self?.log("app: background") }
    }
    center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
      self?.queue.async { self?.log("app: foreground") }
    }
    center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: nil) { [weak self] _ in
      self?.queue.async { self?.log("app: device locked") }
    }
  }

  func log(_ line: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    logs.append("\(stamp) \(line)")
    if logs.count > 300 { logs.removeFirst(logs.count - 300) }
    NSLog("[PhoneBridge] %@", line)
    appendToLogFile("\(stamp) \(line)\n")
    emit?("log", ["line": line])
  }

  /// Keeps the log across launches and while the app runs in the background, where no console
  /// is attached: Application Support/PhoneBridge/log.txt, trimmed to the last ~256 KB.
  private lazy var logFile: URL = {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let dir = base.appendingPathComponent("PhoneBridge", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("log.txt")
  }()

  private func appendToLogFile(_ text: String) {
    guard let data = text.data(using: .utf8) else { return }
    let url = logFile
    if let handle = try? FileHandle(forWritingTo: url) {
      defer { try? handle.close() }
      let size = (try? handle.seekToEnd()) ?? 0
      try? handle.write(contentsOf: data)
      if size > 512 * 1024, let all = try? Data(contentsOf: url) {
        try? all.suffix(256 * 1024).write(to: url, options: .atomic)
      }
    } else {
      try? data.write(to: url, options: .completeFileProtectionUntilFirstUserAuthentication)
    }
  }

  private func setConnection(_ c: Connection) {
    guard connection != c else { return }
    let wasConnected = connection == .connected
    connection = c
    if shownConnection == .connected && (c == .disconnected || c == .searching || c == .connecting) {
      // The grace period runs from the moment the link was lost. Later steps of the
      // reconnect (searching, connecting, a failed attempt) must not start it again.
      if showWork == nil {
        let work = DispatchWorkItem { [weak self] in
          guard let self else { return }
          self.showWork = nil
          self.shownConnection = self.connection
          self.emit?("state", self.stateDictionary())
        }
        showWork = work
        queue.asyncAfter(deadline: .now() + BridgeClient.blipGrace, execute: work)
      }
    } else {
      showWork?.cancel()
      showWork = nil
      shownConnection = c
      emit?("state", stateDictionary())
    }
    if c == .connected || c == .unpaired { notifier.cancelAlert(id: "left-behind") }
    // Only an unexpected link loss with a paired gateway counts as "left behind". The link
    // also drops for a few seconds now and then and comes straight back, so the alert waits
    // a minute and is withdrawn if the phones reconnect first.
    if wasConnected && c == .disconnected && store.pairing?.confirmed == true && probe == nil
      && UserDefaults.standard.object(forKey: "phonebridge.leftBehind") as? Bool ?? true {
      let fa = Locale.preferredLanguages.first?.hasPrefix("fa") == true
      notifier.postAlert(
        id: "left-behind",
        title: fa ? "گوشی اندروید از دسترس خارج شد" : "Android phone out of range",
        body: fa ? "تماس‌ها و پیامک‌ها تا اتصال دوباره به این آیفون نمی‌رسند." : "Calls and messages won't reach this iPhone until it reconnects.",
        after: BridgeClient.leftBehindDelay
      )
    }
  }

  /// Diagnostic, only while the link probe is on: logs the Wi-Fi interfaces' state whenever
  /// it changes (checked every two seconds while the app runs) and at every link loss.
  private var lastRadio = ""
  private func watchRadio() {
    let now = RadioWatch.summary()
    if now != lastRadio {
      lastRadio = now
      log("radio: \(now)")
    }
    queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.watchRadio() }
  }

  /// How long the link must stay down before the "out of range" alert appears.
  static let leftBehindDelay: TimeInterval = 60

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
    if probe != nil, LinkProbe.centralIdleNow {
      // Diagnostic: only the probe runs, to see how a link fares without this app's own
      // central role. Set for one launch with `-phonebridge.centralOff YES`.
      if ble == nil {
        let idle = BleCentral(queue: queue, log: { [weak self] in self?.log($0) })
        idle.idleOnly = true
        ble = idle
      }
      return
    }
    if ble == nil {
      ble = BleCentral(queue: queue, log: { [weak self] in self?.log($0) })
      ble?.onChannel = { [weak self] input, output in self?.attach(input: input, output: output) }
      ble?.onAudioChannel = { [weak self] input, output in self?.queue.async { self?.attachAudio(input: input, output: output) } }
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
      pump.onClose = { [weak self] error in
        self?.queue.async {
          // The streams of a dropped link can report their end after the next link is up.
          guard let self, self.pump === pump else { return }
          self.log("link: closed\(error.map { " (\($0.localizedDescription))" } ?? "")")
          self.linkLost()
        }
      }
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
    if probe != nil { log("radio: at link loss, \(RadioWatch.summary())") }
    // Whatever was written just before the loss may not have arrived: queue it again, ahead
    // of anything issued since.
    let now = Date()
    let unsure = recentCommands.filter { now.timeIntervalSince($0.at) < BridgeClient.resendWindow }
    recentCommands = []
    if !unsure.isEmpty {
      outbox.insert(contentsOf: unsure, at: 0)
      log("link: \(unsure.count) recent command(s) will be sent again")
    }
    pump = nil
    session = nil
    handshake = nil
    audioPump?.close()
    audioPump = nil
    audioCrypto = nil
    // The link often comes back within seconds (the gateway restarts it, or the radio drops
    // briefly); ending the CallKit call at once would hang up on the user. Wait first.
    callsEndWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.connection != .connected else { return }
      self.log("call: link still down, ending calls")
      self.calls.endAll()
    }
    callsEndWork = work
    queue.asyncAfter(deadline: .now() + 20, execute: work)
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

  // MARK: Call audio

  private func attachAudio(input: InputStream, output: OutputStream) {
    guard let session else { return }
    audioPump?.close()
    let crypto = AudioChannelCrypto(session: session)
    let pump = StreamPump(input: input, output: output)
    pump.onData = { [weak self] data in self?.queue.async { self?.receivedAudio(data) } }
    pump.onClose = { [weak self] _ in
      self?.queue.async {
        guard let self, self.audioPump === pump else { return }
        self.log("audio: channel closed")
        self.audioPump = nil
        self.audioCrypto = nil
        self.ble?.audioChannelClosed()
      }
    }
    audioPump = pump
    audioCrypto = crypto
    audioReader = FrameReader()
    pump.start()
    sendAudio(.hello)
    if calls.audio.isPlaying { sendAudio(.start) }
    calls.audio.onPlayingChanged = { [weak self] playing in
      self?.queue.async {
        guard let self else { return }
        self.audioPackets = 0
        self.sendAudio(playing ? .start : .stop)
      }
    }
  }

  private func sendAudio(_ kind: AudioFrameKind) {
    guard let pump = audioPump, let crypto = audioCrypto else { return }
    var body = Data()
    if kind == .start {
      // Codec 1 (Opus), 16 kHz, 20 ms frames.
      body.append(1)
      withUnsafeBytes(of: UInt32(16_000).bigEndian) { body.append(contentsOf: $0) }
      withUnsafeBytes(of: UInt16(20).bigEndian) { body.append(contentsOf: $0) }
    }
    do { pump.write(try Framing.encode(try crypto.seal(kind: kind, payload: body))) } catch { log("audio: send failed \(error)") }
  }

  private func receivedAudio(_ chunk: Data) {
    guard let crypto = audioCrypto else { return }
    do {
      for frame in try audioReader.feed(chunk) {
        guard let f = try? crypto.open(frame), f.kind == .opus else { continue }
        guard let decoder = opus else {
          if audioPackets == 0 { log("audio: no Opus decoder") }
          audioPackets += 1
          continue
        }
        let samples = decoder.decode(f.payload)
        if audioPackets == 0 { log("audio: first packet (\(f.payload.count) bytes -> \(samples.count) samples)") }
        audioPackets += 1
        for s in samples where s != Int16.min && abs(s) > audioStatPeak { audioStatPeak = abs(s) }
        if audioPackets % 250 == 0 {
          log("audio: 5 s received, decoded peak \(audioStatPeak); \(calls.audio.stats())")
          audioStatPeak = 0
          ble?.readRssi()
        }
        calls.audio.enqueue(samples)
      }
    } catch {
      log("audio: bad frame \(error)")
    }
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
          callsEndWork?.cancel()
          callsEndWork = nil
          setConnection(.connected)
          ble?.openAudioChannel()
          // The gateway relays calls only after the client's first envelope.
          send(.ping)
          flushOutbox()
          requestSync()
        }
      }
    } catch {
      log("session: error \(error)")
      pump?.close(error)
    }
  }

  /// Asks the gateway for what changed. Nothing is fetched until the user has chosen where
  /// Phone Bridge takes its data from; with history off, only items newer than the moment the
  /// user turned it off are fetched (messages that arrived while the phones were apart).
  private func requestSync(fullSms: Bool = false, fullCalls: Bool = false) {
    guard DataPrefs.chosen else {
      emit?("state", stateDictionary())
      return
    }
    let smsSince = fullSms ? 0 : (DataPrefs.smsHistory ? store.lastSmsTimestamp : max(store.lastSmsTimestamp, DataPrefs.smsSince))
    notifySyncedSms = !fullSms && store.lastSmsTimestamp > 0
    send(.smsSyncRequest(SmsSyncRequest(sinceMillis: smsSince)))
    let callSince = fullCalls ? 0 : (DataPrefs.callHistory ? store.lastCallTimestamp : max(store.lastCallTimestamp, DataPrefs.callSince))
    send(.callLogSyncRequest(CallLogSyncRequest(sinceMillis: callSince)))
    if DataPrefs.contactsSource != .iphone { send(.contactsSyncRequest) }
  }

  /// Applies the user's data choice: drops what they no longer want, then syncs what they do.
  func setDataSources(source: ContactsSource, smsHistory: Bool, callHistory: Bool) {
    let refetch = DataPrefs.set(source: source, smsHistory: smsHistory, callHistory: callHistory)
    if !smsHistory {
      let since = DataPrefs.smsSince
      store.data.messages.removeAll { $0.timestamp < since }
    }
    if !callHistory {
      let since = DataPrefs.callSince
      store.data.callLog.removeAll { $0.timestamp < since }
    }
    if source == .iphone { store.data.contacts = [] }
    store.persist()
    emit?("state", stateDictionary())
    emit?("changed", ["kinds": ["messages", "callLog", "contacts"]])
    if connection == .connected { requestSync(fullSms: refetch.sms, fullCalls: refetch.calls) }
  }

  /// Turns copying gateway contacts into the iPhone's Contacts on or off.
  func setSaveToIphone(_ on: Bool) {
    DataPrefs.setSaveToIphone(on)
    emit?("state", stateDictionary())
    if on, DataPrefs.contactsSource != .iphone { contacts.sync(store.data.contacts) { [weak self] _, _, _ in self?.iphoneContacts.reload() } }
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
      let rows = batch.messages.map(ClientStore.StoredSms.init)
      // A message that arrived while the link was down comes with the next sync, not live.
      let dayAgo = Int64(Date().timeIntervalSince1970 * 1000) - 24 * 3600 * 1000
      let missed = notifySyncedSms && probe == nil ? rows.filter { !$0.read && $0.timestamp > dayAgo && store.isUnseenIncoming($0) } : []
      store.upsert(rows)
      if !missed.isEmpty { log("sms: \(missed.count) arrived while the link was down") }
      for sms in missed.suffix(5) {
        notifier.postSms(threadId: sms.threadId, address: sms.address,
                         senderName: displayName(for: sms.address), body: sms.body, messageId: sms.id)
      }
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
      acknowledged(requestId: r.requestId)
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
        if DataPrefs.contactsSource != .iphone { store.data.contacts = pendingContacts }
        pendingContacts = []
        store.persist()
        log("sync: contacts \(store.data.contacts.count)")
        emit?("changed", ["kinds": ["contacts"]])
        if DataPrefs.saveToIphone, DataPrefs.contactsSource != .iphone {
          contacts.sync(store.data.contacts) { [weak self] _, _, _ in self?.iphoneContacts.reload() }
        }
      }
    case .callLogBatch(let batch):
      store.upsert(calls: batch.entries.map(ClientStore.StoredCall.init))
      if batch.isLast { store.persist(); emit?("changed", ["kinds": ["callLog"]]) }
    case .callIncoming(let c):
      log("call: incoming \(c.callId) (app \(BleCentral.appStateName()))")
      calls.reportIncoming(callId: c.callId, number: c.number, name: displayName(for: c.number))
    case .callStateChanged(let s):
      log("call: \(s.callId) \(s.state)")
      calls.stateChanged(callId: s.callId,
                         active: s.state == .active,
                         ended: s.state == .ended,
                         remoteEnded: s.endReason == .remoteHangup,
                         answeredElsewhere: s.endReason == .answeredOnGateway,
                         declinedElsewhere: s.endReason == .declinedOnGateway)
      if s.state == .ended { send(.callLogSyncRequest(CallLogSyncRequest(sinceMillis: store.lastCallTimestamp))) }
    case .callDialResult(let r):
      acknowledged(requestId: r.requestId)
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
    if key.count == 10, DataPrefs.contactsSource != .iphone, let match = store.data.contacts.first(where: { c in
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
    guard let session, let pump else {
      // A tap on Answer or Send must not be lost because the link is down for a second.
      if BridgeClient.isCommand(message), store.pairing?.confirmed == true {
        outbox.append((Date(), message))
        queue.asyncAfter(deadline: .now() + BridgeClient.outboxLifetime + 0.5) { [weak self] in self?.expireOutbox() }
      }
      return
    }
    do { pump.write(try Framing.encode(try session.seal(message))) } catch { log("send failed \(error)") }
    if BridgeClient.isCommand(message) {
      let now = Date()
      recentCommands.removeAll { now.timeIntervalSince($0.at) >= BridgeClient.resendWindow }
      recentCommands.append((now, message))
    }
  }

  /// Commands worth keeping through a link drop. Keypad tones are left out: a tone sent twice
  /// would press the key twice.
  private static func isCommand(_ message: Message) -> Bool {
    switch message {
    case .smsSend, .callAnswer, .callReject, .callEnd, .callDial, .hotspotSet, .ringGateway: return true
    default: return false
    }
  }

  /// The gateway answered this request, so it need not be sent again.
  private func acknowledged(requestId: Int64) {
    let done: ((at: Date, message: Message)) -> Bool = { item in
      switch item.message {
      case .smsSend(let m): return m.requestId == requestId
      case .callDial(let m): return m.requestId == requestId
      default: return false
      }
    }
    recentCommands.removeAll(where: done)
    outbox.removeAll(where: done)
  }

  private func flushOutbox() {
    expireOutbox()
    let waiting = outbox
    outbox = []
    if !waiting.isEmpty { log("link: sending \(waiting.count) queued command(s)") }
    for item in waiting { send(item.message) }
  }

  /// Gives up on commands that waited too long: an unsent SMS shows as failed, a dial ends.
  private func expireOutbox() {
    let now = Date()
    let expired = outbox.filter { now.timeIntervalSince($0.at) >= BridgeClient.outboxLifetime }
    guard !expired.isEmpty else { return }
    outbox.removeAll { now.timeIntervalSince($0.at) >= BridgeClient.outboxLifetime }
    log("link: dropped \(expired.count) command(s) that waited \(Int(BridgeClient.outboxLifetime)) s")
    var messagesChanged = false
    for item in expired {
      switch item.message {
      case .smsSend(let sms):
        if let i = store.data.messages.firstIndex(where: { $0.id == "local-\(sms.requestId)" }) {
          store.data.messages[i].status = "failed"
          messagesChanged = true
        }
      case .callDial:
        calls.dialResult(ok: false, callId: nil)
      default:
        break
      }
    }
    if messagesChanged { store.persist(); emit?("changed", ["kinds": ["messages"]]) }
  }

  private func requestId() -> Int64 { defer { nextRequestId += 1 }; return nextRequestId }

  func sendSms(address: String, body: String, simSlot: Int32?) {
    let id = requestId()
    let local = ClientStore.StoredSms(id: "local-\(id)", threadId: store.data.messages.last(where: { $0.address == address })?.threadId ?? "t-\(address)",
                                      address: address, body: body, timestamp: Int64(Date().timeIntervalSince1970 * 1000),
                                      direction: "out", read: true, simSlot: simSlot, status: store.pairing?.confirmed == true ? "sending" : "failed")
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
    var d: [String: Any] = ["connection": shownConnection.rawValue, "data": DataPrefs.dictionary]
    if var call = calls.current {
      if call.name == nil { call.name = displayName(for: call.number) }
      d["call"] = call.dictionary
    }
    if let p = store.pairing { d["gatewayName"] = p.gatewayName; d["paired"] = p.confirmed }
    return d
  }

  func snapshot() -> [String: Any] {
    var d = stateDictionary()
    d["messages"] = store.data.messages.map(\.dictionary)
    let rows = ContactMerge.merge(iphone: DataPrefs.contactsSource == .android ? [] : iphoneContacts.all,
                                  android: store.data.contacts, source: DataPrefs.contactsSource,
                                  savedFromAndroid: Set(contacts.created.values))
    d["contacts"] = rows.map { row -> [String: Any] in
      var c = row.contact.dictionary
      c["origin"] = row.origin
      return c
    }
    d["callLog"] = store.data.callLog.map(\.dictionary)
    if let s = store.data.status { d["gateway"] = s.dictionary }
    return d
  }
}
