import BridgeProtocol
import Foundation

/// Persistent client state: pairing, messages, contacts, call log and the last gateway status.
/// All access happens on the bridge queue.
final class ClientStore {
  struct Pairing: Codable {
    var gatewayId: String
    var gatewayName: String
    var gatewayStaticPublicKey: Data
    var confirmed: Bool
  }

  struct StoredSms: Codable {
    var id: String
    var threadId: String
    var address: String
    var body: String
    var timestamp: Int64
    var direction: String
    var read: Bool
    var simSlot: Int32?
    var status: String?
  }

  struct StoredContact: Codable {
    var id: String
    var displayName: String
    var phones: [[String: String]]
    var photoJpeg: Data?
  }

  struct StoredCall: Codable {
    var id: String
    var number: String
    var timestamp: Int64
    var durationSec: Int32
    var kind: String
    var simSlot: Int32?
  }

  struct StoredStatus: Codable {
    var deviceName: String
    var batteryPercent: Int32
    var charging: Bool
    var hotspotEnabled: Bool
    var sims: [[String: String]]
  }

  struct Snapshot: Codable {
    var messages: [StoredSms] = []
    var contacts: [StoredContact] = []
    var callLog: [StoredCall] = []
    var status: StoredStatus?
  }

  private(set) var pairing: Pairing?
  var data = Snapshot()
  private let dir: URL

  init() {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    dir = base.appendingPathComponent("PhoneBridge", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    pairing = load(Pairing.self, "pairing.json")
    data = load(Snapshot.self, "data.json") ?? Snapshot()
  }

  // MARK: Keys

  func clientStaticKey() -> X25519KeyPair {
    if let raw = Keychain.read("client-static"), let key = try? X25519KeyPair(privateKey: raw) { return key }
    let key = X25519KeyPair.generate()
    Keychain.write("client-static", key.privateKey)
    return key
  }

  // MARK: Pairing

  func setPairing(_ p: Pairing?) {
    pairing = p
    if let p { save(p, "pairing.json") } else { try? FileManager.default.removeItem(at: dir.appendingPathComponent("pairing.json")) }
  }

  func reset() {
    setPairing(nil)
    data = Snapshot()
    persist()
  }

  // MARK: Data

  func persist() { save(data, "data.json") }

  /// Sync cursor: the newest message the gateway's provider has confirmed. Provisional copies
  /// are left out so a sync still returns the rows that will replace them.
  var lastSmsTimestamp: Int64 {
    let confirmed = data.messages.filter { !ClientStore.isProvisional($0) }.map(\.timestamp).max() ?? 0
    return max(0, confirmed - 1)
  }
  var lastCallTimestamp: Int64 { data.callLog.map(\.timestamp).max() ?? 0 }

  /// True for an incoming message this store has never held in any form: neither its provider
  /// row nor the live copy that arrives when the message is received while connected.
  func isUnseenIncoming(_ m: StoredSms) -> Bool {
    guard m.direction == "in" else { return false }
    let digits = ClientStore.numberKey(m.address)
    return !data.messages.contains { known in
      known.id == m.id || (ClientStore.isProvisional(known) && known.direction == "in" && known.body == m.body
        && ClientStore.numberKey(known.address) == digits && abs(known.timestamp - m.timestamp) < 180_000)
    }
  }

  func upsert(_ sms: [StoredSms]) {
    var byId = Dictionary(data.messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    // Provisional copies are few (recent sends and live receives); search only those, so a
    // first sync of thousands of rows stays linear.
    var provisional = byId.values.filter(ClientStore.isProvisional)
    for m in sms {
      // The same SMS can arrive live (id from the receive time), as a local echo of a send
      // ("local-…" or a negative id), and later from a sync (the provider's row id). Keep one.
      if ClientStore.isProvisional(m) {
        provisional.removeAll { $0.id == m.id }
        provisional.append(m)
      } else if !provisional.isEmpty {
        // Only provisional copies collapse into a provider row; two real rows stay, even when
        // identical (a code sent twice, "ok" twice). Each provider row replaces at most one
        // provisional copy: the closest in time.
        let digits = ClientStore.numberKey(m.address)
        let match = provisional
          .filter { $0.id != m.id && $0.direction == m.direction && $0.body == m.body
            && ClientStore.numberKey($0.address) == digits && abs($0.timestamp - m.timestamp) < 180_000 }
          .min { abs($0.timestamp - m.timestamp) < abs($1.timestamp - m.timestamp) }
        if let match {
          byId.removeValue(forKey: match.id)
          provisional.removeAll { $0.id == match.id }
        }
      }
      byId[m.id] = m
    }
    data.messages = byId.values.sorted { $0.timestamp < $1.timestamp }
  }

  /// A local echo ("local-…"), a send result (negative id) or a live receive (id = timestamp,
  /// 13 digits). Provider row ids are small positive numbers.
  static func isProvisional(_ m: StoredSms) -> Bool {
    if m.id.hasPrefix("local-") || m.id.hasPrefix("-") { return true }
    return m.id.count >= 12
  }

  /// Last 10 digits of a phone number, or the raw sender ID for alphanumeric senders.
  static func numberKey(_ address: String) -> String {
    let digits = address.filter(\.isNumber)
    return digits.count >= 7 ? String(digits.suffix(10)) : address.lowercased()
  }

  func upsert(calls: [StoredCall]) {
    var byId = Dictionary(uniqueKeysWithValues: data.callLog.map { ($0.id, $0) })
    for c in calls { byId[c.id] = c }
    data.callLog = byId.values.sorted { $0.timestamp > $1.timestamp }
  }

  // MARK: File I/O

  private func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
    guard let raw = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
    return try? JSONDecoder().decode(type, from: raw)
  }

  private func save<T: Encodable>(_ value: T, _ name: String) {
    guard let raw = try? JSONEncoder().encode(value) else { return }
    try? raw.write(to: dir.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}

// MARK: - Protocol to store mapping

extension ClientStore.StoredSms {
  init(_ m: Sms) {
    id = String(m.id)
    threadId = String(m.threadId)
    address = m.address
    body = m.body
    timestamp = m.timestampMillis
    direction = m.direction == .outgoing ? "out" : "in"
    read = m.read
    simSlot = m.simSlot
    status = m.direction == .outgoing ? "sent" : nil
  }

  var dictionary: [String: Any] {
    var d: [String: Any] = ["id": id, "threadId": threadId, "address": address, "body": body,
                            "timestamp": Double(timestamp), "direction": direction, "read": read]
    if let simSlot { d["simSlot"] = Int(simSlot) }
    if let status { d["status"] = status }
    return d
  }
}

extension ClientStore.StoredContact {
  init(_ c: Contact) {
    id = c.id
    displayName = c.displayName
    phones = c.phones.map { ["number": $0.number, "label": $0.label] }
    photoJpeg = c.photoJpeg
  }

  var dictionary: [String: Any] {
    ["id": id, "displayName": displayName, "phones": phones]
  }
}

extension ClientStore.StoredCall {
  init(_ e: CallLogEntry) {
    id = String(e.id)
    number = e.number
    timestamp = e.timestampMillis
    durationSec = e.durationSec
    switch e.kind {
    case .incoming: kind = "incoming"
    case .outgoing: kind = "outgoing"
    case .missed: kind = "missed"
    case .rejected: kind = "rejected"
    case .blocked: kind = "blocked"
    }
    simSlot = e.simSlot
  }

  var dictionary: [String: Any] {
    var d: [String: Any] = ["id": id, "number": number, "timestamp": Double(timestamp),
                            "durationSec": Int(durationSec), "kind": kind]
    if let simSlot { d["simSlot"] = Int(simSlot) }
    return d
  }
}

extension ClientStore.StoredStatus {
  init(_ s: GatewayStatus) {
    deviceName = s.deviceName
    batteryPercent = s.batteryPercent
    charging = s.charging
    hotspotEnabled = s.hotspotEnabled
    sims = s.sims.map { sim in
      let network: String
      switch sim.networkType {
      case .nr: network = "5G"
      case .lte: network = "4G"
      case .threeG: network = "3G"
      case .twoG: network = "2G"
      default: network = ""
      }
      return ["slot": String(sim.slot), "carrierName": sim.carrierName,
              "signalLevel": String(sim.signalLevel), "networkType": network]
    }
  }

  var dictionary: [String: Any] {
    ["deviceName": deviceName, "batteryPercent": Int(batteryPercent), "charging": charging,
     "hotspotEnabled": hotspotEnabled,
     "sims": sims.map { s -> [String: Any] in
       ["slot": Int(s["slot"] ?? "0") ?? 0, "carrierName": s["carrierName"] ?? "",
        "signalLevel": Int(s["signalLevel"] ?? "0") ?? 0, "networkType": s["networkType"] ?? ""]
     }]
  }
}
